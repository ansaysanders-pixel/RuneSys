//! Enumerates the public API of a crate and produces candidate shims.
use crate::types::*;
use crate::world::{key, World};
use serde_json::{json, Value};
use std::collections::{BTreeSet, HashMap, HashSet};

pub struct Api {
    pub krate: String,
    pub path: String,
    pub sig: String,
    pub doc: String,
    pub variants: Vec<Variant>,
    pub reason: String,
}
pub struct Variant { pub words: Vec<String>, pub params: String, pub body: String, pub note: String }

pub struct Gen<'w> {
    pub w: &'w World,
    pub inst: HashMap<String, Vec<String>>,
    pub out: Vec<Api>,
    seen: HashSet<(usize, String)>,
    names: HashMap<String, usize>,
    krate: String,
    root: usize,
}

const STD_TRAITS: &[&str] = &["Clone", "Default", "Iterator", "DoubleEndedIterator", "ExactSizeIterator", "FromStr", "PartialEq", "PartialOrd", "Ord",
    "Add", "Sub", "Mul", "Div", "Rem", "Neg", "Not", "BitAnd", "BitOr", "BitXor", "Shl", "Shr", "AddAssign", "SubAssign", "MulAssign", "DivAssign",
    "From", "TryFrom", "AsRef", "Deref", "DerefMut", "Extend", "Read", "Write", "Seek", "BufRead"];

struct Owner<'a> { ty: String, expr: String, self_ty: Value, item: &'a Value, krate: usize, generics: HashMap<String, Value> }

impl<'w> Gen<'w> {
    pub fn new(w: &'w World, inst: HashMap<String, Vec<String>>) -> Self {
        Gen { w, inst, out: vec![], seen: Default::default(), names: Default::default(), krate: String::new(), root: 0 }
    }
    pub fn krate(&mut self, name: &str, c: usize) -> bool {
        let Some(doc) = self.w.doc(c) else { return false };
        self.krate = name.into();
        self.root = c;
        self.seen.clear();
        let root = doc["root"].clone();
        self.visit(c, &root, name, None);
        true
    }
    /// Drops trait listings whose methods are callable through some implementing type.
    pub fn finish(&mut self) {
        let done: HashSet<String> = self.out.iter().flat_map(|a| &a.variants).filter_map(|v| { let (t, m) = v.body.split_once(" as ")?.1.split_once(">::")?; Some(format!("{}::{}", last(t.split('<').next()?), m.split(['(', ':']).next()?)) }).collect();
        self.out.retain(|a| !(a.reason.starts_with("trait method") && { let mut p = a.path.rsplit("::"); let m = p.next().unwrap(); done.contains(&format!("{}::{m}", p.next().unwrap_or(""))) }));
    }

    fn push(&mut self, path: String, sig: String, item: &Value, r: R<Vec<Variant>>) {
        let n = self.names.entry(path.clone()).or_insert(0);
        *n += 1;
        let path = if *n > 1 { format!("{path}#{n}") } else { path };
        let doc = item["docs"].as_str().unwrap_or("").lines().next().unwrap_or("").to_string();
        let (variants, reason) = match r { Ok(v) => (v, String::new()), Err(e) => (vec![], e) };
        self.out.push(Api { krate: self.krate.clone(), path, sig, doc, variants, reason });
    }

    fn visit(&mut self, c: usize, id: &Value, path: &str, rename: Option<&str>) {
        let Some((c, id)) = self.w.resolve(c, id) else { return };
        let Some(it) = self.w.item(c, &id) else { return };
        let (k, v) = kind(&it["inner"]);
        let full = match (rename, it["name"].as_str()) { (Some(r), _) => format!("{path}::{r}"), (None, Some(n)) => format!("{path}::{n}"), _ => path.to_string() };
        if !matches!(k, "module" | "use") { self.w.names.borrow_mut().entry((c, key(&id))).or_insert_with(|| full.clone()); }
        let env = |g: HashMap<String, Value>| Env::new(self.w, c, g, Default::default(), None);
        match k {
            "module" => {
                if !self.seen.insert((c, key(&id))) { return; }
                let here = if v["is_crate"] == true && rename.is_none() { path.to_string() } else { full };
                let items = v["items"].as_array().cloned().unwrap_or_default();
                // Named exports first so shorter paths win over nested modules.
                let is_mod = |i: &&Value| self.w.item(c, i).is_some_and(|x| x["inner"].get("module").is_some());
                let (mods, rest): (Vec<_>, Vec<_>) = items.iter().partition(is_mod);
                for i in rest.into_iter().chain(mods) {
                    if self.w.item(c, i).is_some_and(|x| x["visibility"] == "public") { self.visit(c, i, &here, None); }
                }
            }
            "use" => {
                let name = v["name"].as_str().unwrap_or("");
                if v["id"].is_null() { return; }
                if v["is_glob"] == true { self.glob(c, &v["id"], path) } else { self.visit(c, &v["id"], path, Some(name)) }
            }
            "function" => {
                if self.seen.insert((c, key(&id))) { self.function(c, it, full.clone(), full, None, HashMap::new()); }
            }
            "constant" | "static" => {
                if !self.seen.insert((c, key(&id))) { return; }
                let t = if k == "constant" { &v["type"] } else { &v["type"] };
                if v["is_mutable"] == true || v["is_unsafe"] == true { return; }
                let e = env(HashMap::new());
                let r = e.ret(t, &full).map(|b| vec![variant(Args::default(), b, String::new())]);
                self.push(full.clone(), format!("const {full}: {}", show(t)), it, r);
            }
            "struct" | "enum" | "union" => self.ty(c, &id, it, full, None),
            "type_alias" => {
                if !self.seen.insert((c, key(&id))) { return; }
                let t = &v["type"];
                if let Some(p) = t.get("resolved_path") {
                    if !v["generics"]["params"].as_array().unwrap().is_empty() { return; }
                    if let Some((c2, i2)) = self.w.resolve(c, &p["id"]) {
                        if let Some(it2) = self.w.item(c2, &i2) {
                            if matches!(kind(&it2["inner"]).0, "struct" | "enum") && !type_args(p).is_empty() { self.ty(c2, &i2, it2, full, Some(type_args(p).iter().map(|t| if c2 == c { t.clone() } else { unbind(t) }).collect())); }
                        }
                    }
                }
            }
            "trait" => {
                if !self.seen.insert((c, key(&id))) { return; }
                for m in v["items"].as_array().cloned().unwrap_or_default() {
                    if let Some(mi) = self.w.item(c, &m) {
                        if mi["inner"].get("function").is_none() { continue; }
                        let n = mi["name"].as_str().unwrap_or("").to_string();
                        let r = Err("trait method: call it through an implementing type".into());
                        self.push(format!("{full}::{n}"), format!("trait fn {n}"), mi, r);
                    }
                }
            }
            "macro" | "proc_macro" => {
                if self.seen.insert((c, key(&id))) { self.push(format!("{full}!"), "macro".into(), it, Err("macro: expand it inside a glue crate".into())); }
            }
            _ => {}
        }
    }

    fn glob(&mut self, c: usize, id: &Value, path: &str) {
        let Some((c, id)) = self.w.resolve(c, id) else { return };
        let Some(it) = self.w.item(c, &id) else { return };
        if !self.seen.insert((c, format!("glob:{}:{path}", key(&id)))) { return; }
        let items = it["inner"]["module"]["items"].as_array().or(it["inner"]["enum"]["variants"].as_array()).cloned().unwrap_or_default();
        if it["inner"].get("enum").is_some() { return; }
        for i in items {
            if self.w.item(c, &i).is_some_and(|x| x["visibility"] == "public") { self.visit(c, &i, path, None); }
        }
    }

    fn ty(&mut self, c: usize, id: &Value, it: &'w Value, full: String, given: Option<Vec<Value>>) {
        let v = kind(&it["inner"]).1;
        let tps: Vec<&Value> = v["generics"]["params"].as_array().unwrap().iter().filter(|p| p["kind"].get("lifetime").is_none()).collect();
        // (label, expression type, arguments)
        let insts: Vec<(String, String, Vec<Value>)> = if let Some(g) = given { vec![(full.clone(), full.clone(), g)] }
            else if tps.is_empty() { vec![(full.clone(), full.clone(), vec![])] }
            else if let Some(l) = self.inst.get(&full).cloned() {
                l.iter().map(|s| (format!("{full}<{s}>"), format!("{full}<{s}>"), split_top(s).iter().map(|x| parse_ty(x)).collect())).collect()
            } else {
                let d: Vec<Value> = tps.iter().map(|p| p["kind"]["type"]["default"].clone()).collect();
                if !d.iter().any(|x| x.is_null()) { vec![(full.clone(), full.clone(), d)] }
                else if let Some(a) = self.only_impl(c, v, tps.len()) { vec![(full.clone(), format!("{full}<{}>", vec!["_"; tps.len()].join(", ")), a)] }
                else if tps.iter().all(|p| p["kind"].get("type").is_some()) {
                    // RuneSys values are 64-bit words, so an uninstantiated container holds words.
                    let a: Vec<Value> = tps.iter().map(|p| p["kind"]["type"]["default"].clone()).map(|d| if d.is_null() { prim("u64") } else { d }).collect();
                    let n = d.iter().filter(|x| x.is_null()).count();
                    let l = format!("{full}<{}>", vec!["u64"; n].join(", "));
                    vec![(l.clone(), l, a)]
                } else {
                    if self.seen.insert((c, key(id))) {
                        for m in self.methods(c, v) { self.push(format!("{full}::{}", m["name"].as_str().unwrap_or("?")), String::new(), m, Err(format!("generic type: add \"{full}\" to [rust-inst]"))); }
                    }
                    return;
                }
            };
        if !self.seen.insert((c, format!("{}:{}", key(id), insts.iter().map(|i| i.2.iter().map(show).collect::<Vec<_>>().join(",")).collect::<Vec<_>>().join(";")))) { return; }
        for (name, expr, args) in insts {
            let mut g = HashMap::new();
            for (i, p) in tps.iter().enumerate() {
                let t = args.get(i).cloned().unwrap_or_else(|| p["kind"]["type"]["default"].clone());
                g.insert(p["name"].as_str().unwrap().to_string(), t);
            }
            let ls: Vec<Value> = v["generics"]["params"].as_array().unwrap().iter().filter(|p| p["kind"].get("lifetime").is_some()).map(|p| json!({"lifetime": p["name"]})).collect();
            let mut a = ls; a.extend(args.iter().map(|t| json!({ "type": t })));
            let self_ty = json!({"resolved_path": {"path": it["name"], "id": id, "args": {"angle_bracketed": {"args": a, "constraints": []}}}});
            g.insert("Self".into(), self_ty.clone());
            let ow = Owner { ty: name, expr, self_ty, item: v, krate: c, generics: g };
            self.data(&ow, it, &full);
            self.impls(&ow);
        }
    }
    /// Concrete arguments when a generic type's inherent methods exist for one instantiation only.
    fn only_impl(&self, c: usize, v: &Value, n: usize) -> Option<Vec<Value>> {
        let mut found: Option<Vec<Value>> = None;
        for i in v["impls"].as_array()? {
            let im = &self.w.item(c, i)?["inner"]["impl"];
            if !im["trait"].is_null() { continue; }
            let a = type_args(&im["for"]["resolved_path"]);
            if a.len() != n || a.iter().any(|t| t.to_string().contains("\"generic\"")) { return None; }
            if found.as_ref().is_some_and(|f| *f != a) { return None; }
            found = Some(a);
        }
        found
    }
    fn methods(&self, c: usize, v: &Value) -> Vec<&'w Value> {
        v["impls"].as_array().into_iter().flatten().filter_map(|i| self.w.item(c, i)).filter(|i| i["inner"]["impl"]["trait"].is_null())
            .flat_map(|i| i["inner"]["impl"]["items"].as_array().unwrap()).filter_map(|m| self.w.item(c, m))
            .filter(|m| m["visibility"] == "public" && m["inner"].get("function").is_some()).collect()
    }

    /// Constructors, field access and enum discriminants.
    fn data(&mut self, o: &Owner, it: &Value, bare: &str) {
        let env = Env::new(self.w, o.krate, o.generics.clone(), Default::default(), None);
        let tn = &o.ty;
        let mut self_life = Life::default();
        env.lifetimes(&o.self_ty, &mut self_life);
        let field = |f: &Value| self.w.item(o.krate, f);
        let mut made = vec![];
        if let Some(k) = o.item.get("kind") {
            let non_ex = it["attrs"].to_string().contains("non_exhaustive");
            let fs: Vec<&Value> = k["plain"]["fields"].as_array().or(k["tuple"].as_array()).into_iter().flatten().filter_map(field).collect();
            let hidden = k["plain"]["has_stripped_fields"] == true || k["tuple"].as_array().is_some_and(|t| t.len() != fs.len()) || fs.iter().any(|f| f["visibility"] != "public");
            for f in fs.iter().filter(|f| f["visibility"] == "public") {
                let n = f["name"].as_str().unwrap();
                let t = &f["inner"]["struct_field"];
                let by = json!({"borrowed_ref": {"lifetime": null, "is_mutable": false, "type": env.norm(t)}});
                let b = env.ret(&by, &format!("&get::<{}>(g, a0).{n}", o.expr)).map(|b| Variant { words: vec!["self: &".into()], params: "a0: u64".into(), body: format!("let mut src = Src::default(); src.tie(a0, false); {b}"), note: "borrows".into() });
                made.push((format!("{tn}::{n}"), format!("{tn}.{n}: {}", show(t)), *f, b.map(|b| vec![b])));
                let mut a = Args::default(); a.words.push("self: &mut".into());
                let s = env.param(t, n, &mut a, &self_life).map(|e| vec![variant(a, format!("get_mut::<{}>(g, a0).{n} = {e}; 0", o.expr), String::new())]);
                made.push((format!("{tn}::set_{n}"), format!("{tn}.{n} = {}", show(t)), *f, s));
            }
            if !hidden && !non_ex {
                let mut a = Args::default();
                let tup = k.get("tuple").is_some();
                let es: R<Vec<String>> = fs.iter().map(|f| env.param(&f["inner"]["struct_field"], f["name"].as_str().unwrap(), &mut a, &self_life).map(|e| format!("{}: {e}", f["name"].as_str().unwrap()))).collect();
                let r = es.map(|e| vec![variant(a, format!("let v: {} = {bare} {{ {} }}; own(v, &src)", o.expr, e.join(", ")), String::new())]);
                made.push((format!("{tn}::{{}}"), format!("{} literal", if tup { "tuple struct" } else { "struct" }), it, r));
            }
        }
        if let Some(vs) = o.item["variants"].as_array() {
            let mut arms = String::new();
            for (i, vid) in vs.iter().enumerate() {
                let Some(vi) = field(vid) else { continue };
                let n = vi["name"].as_str().unwrap();
                arms += &format!("{bare}::{n} {{ .. }} => {i}, ");
                let k = &vi["inner"]["variant"]["kind"];
                let ids: Vec<Value> = k["struct"]["fields"].as_array().or(k["tuple"].as_array()).cloned().unwrap_or_default();
                let fs: Vec<&Value> = ids.iter().filter_map(field).collect();
                let mut a = Args::default();
                let es: R<Vec<String>> = fs.iter().map(|f| env.param(&f["inner"]["struct_field"], f["name"].as_str().unwrap(), &mut a, &self_life).map(|e| format!("{}: {e}", f["name"].as_str().unwrap()))).collect();
                let r = es.map(|e| vec![variant(a, format!("let v: {} = {bare}::{n} {{ {} }}; own(v, &src)", o.expr, e.join(", ")), String::new())]);
                made.push((format!("{tn}::{n}"), format!("{tn}::{n} (variant {i})"), vi, r));
                for f in fs {
                    let fnm = f["name"].as_str().unwrap();
                    let by = json!({"borrowed_ref": {"lifetime": null, "is_mutable": false, "type": env.norm(&f["inner"]["struct_field"])}});
                    let r = env.ret(&by, "v").map(|b| vec![Variant { words: vec!["self: &".into()], params: "a0: u64".into(), note: "borrows".into(),
                        body: format!("let mut src = Src::default(); src.tie(a0, false); #[allow(unreachable_patterns)] match get::<{}>(g, a0) {{ {bare}::{n} {{ {fnm}: v, .. }} => {b}, _ => none() }}", o.expr) }]);
                    made.push((format!("{tn}::{n}::{fnm}"), format!("payload of {tn}::{n}: {}", show(&f["inner"]["struct_field"])), f, r));
                }
            }
            if !vs.is_empty() {
                let b = format!("#[allow(unreachable_patterns)] match get::<{}>(g, a0) {{ {arms} _ => u64::MAX }}", o.expr);
                made.push((format!("{tn}::variant"), "variant index".into(), it, Ok(vec![Variant { words: vec!["self: &".into()], params: "a0: u64".into(), body: b, note: String::new() }])));
            }
        }
        for (p, s, i, r) in made { self.push(p, s, i, r); }
    }

    fn impls(&mut self, o: &Owner) {
        let c = o.krate;
        for iid in o.item["impls"].as_array().cloned().unwrap_or_default() {
            let Some(im) = self.w.item(c, &iid) else { continue };
            let im = &im["inner"]["impl"];
            if im["is_synthetic"] == true ||  im["is_negative"] == true { continue; }
            let blanket = !im["blanket_impl"].is_null();
            if !blanket && im["for"].get("resolved_path").is_none() { continue; }
            let mut g = o.generics.clone();
            if let (true, Some(n)) = (blanket, im["blanket_impl"]["generic"].as_str()) { g.insert(n.into(), o.self_ty.clone()); }
            // Bind the impl's own parameter names to the chosen instantiation.
            let (mine, theirs) = (type_args(&im["for"]["resolved_path"]), type_args(&o.self_ty["resolved_path"]));
            for (m, t) in mine.iter().zip(&theirs) { if let Some(n) = m["generic"].as_str() { g.insert(n.into(), t.clone()); } }
            let items: Vec<&Value> = im["items"].as_array().unwrap().iter().filter_map(|i| self.w.item(c, i)).collect();
            let tr = &im["trait"];
            if tr.is_null() {
                for m in items {
                    let n = m["name"].as_str().unwrap_or("");
                    if m["visibility"] != "public" { continue; }
                    let (k, v) = kind(&m["inner"]);
                    if k == "function" { self.function(c, m, format!("{}::{n}", o.ty), format!("<{}>::{n}", o.expr), Some(o), g.clone()); }
                    if k == "assoc_const" {
                        let e = Env::new(self.w, c, g.clone(), Default::default(), None);
                        let r = e.ret(&v["type"], &format!("<{}>::{n}", o.expr)).map(|b| vec![variant(Args::default(), b, String::new())]);
                        self.push(format!("{}::{n}", o.ty), format!("const {n}: {}", show(&v["type"])), m, r);
                    }
                }
                continue;
            }
            let tn = last(tr["path"].as_str().unwrap_or("")).to_string();
            for i in &items { if let Some(t) = i["inner"].get("assoc_type") { g.insert(format!("Self::{}", i["name"].as_str().unwrap()), t["type"].clone()); } }
            let life_note = |b: &str| Variant { words: vec!["self: &".into()], params: "a0: u64".into(), body: b.into(), note: String::new() };
            if tn == "Display" { self.push(format!("{}::to_string", o.ty), "fn(&self) -> String".into(), &Value::Null, Ok(vec![life_note(&format!("bytes(get::<{}>(g, a0).to_string())", o.expr))])); continue; }
            if tn == "Debug" { self.push(format!("{}::debug", o.ty), "fn(&self) -> String".into(), &Value::Null, Ok(vec![life_note(&format!("bytes(format!(\"{{:?}}\", get::<{}>(g, a0)))", o.expr))])); continue; }
            if tn == "Future" {
                let e = Env::new(self.w, c, g.clone(), Default::default(), None);
                let r = e.ret(g.get("Self::Output").unwrap_or(&Value::Null), &format!("run(take::<{}>(a0))", o.expr)).map(|b| vec![life_note(&format!("let mut src = Src::default(); src.inherit(a0); {b}"))]);
                self.push(format!("{}::await", o.ty), "async result".into(), &Value::Null, r); continue;
            }
            // Foreign traits are followed into the crate that defines them.
            let home = self.w.resolve(c, &tr["id"]);
            let local = home.as_ref().and_then(|(d, i)| self.w.item(*d, i));
            if local.is_none() && (blanket || !STD_TRAITS.contains(&tn.as_str())) { continue; }
            let tc = home.as_ref().map(|h| h.0).unwrap_or(c);
            let tpath = match &home {
                Some(h) => match self.trait_path(h) { Some(p) => p, None => continue },
                None => std_trait(&tn),
            };
            let ta = type_args(tr);
            let targs = if ta.is_empty() { String::new() } else { format!("<{}>", ta.iter().map(|t| spell(self.w, c, &subst(t, &g))).collect::<Vec<_>>().join(", ")) };
            let mut all: Vec<(usize, &Value)> = items.iter().map(|i| (c, *i)).filter(|i| i.1["inner"].get("function").is_some()).collect();
            if let Some(l) = local {
                if let Some(ps) = l["inner"]["trait"]["generics"]["params"].as_array() {
                    for (p, t) in ps.iter().filter(|p| p["kind"].get("type").is_some()).zip(&ta) { g.insert(p["name"].as_str().unwrap().into(), subst(t, &g)); }
                }
                for d in l["inner"]["trait"]["items"].as_array().unwrap() {
                    let Some(d) = self.w.item(tc, d) else { continue };
                    if d["inner"].get("function").is_some() && !all.iter().any(|a| a.1["name"] == d["name"]) { all.push((tc, d)); }
                }
            }
            for (mc, m) in all {
                let n = m["name"].as_str().unwrap_or("");
                if matches!(n, "clone_from" | "ne") { continue; }
                let label = if !ta.is_empty() { format!("{n}<{}>", ta.first().map(show).unwrap_or_default()) } else { n.into() };
                let g = if mc == c { g.clone() } else { g.iter().map(|(k, v)| (k.clone(), unbind(v))).collect() };
                self.function(mc, m, format!("{}::{label}", o.ty), format!("<{} as {tpath}{targs}>::{n}", o.expr), Some(o), g);
            }
        }
    }

    /// Shortest public path to a trait from the crate being bound, else from any direct dependency.
    fn trait_path(&self, target: &(usize, Value)) -> Option<String> {
        fn find(w: &World, c: usize, m: &Value, target: &(usize, Value), at: &str, depth: u32) -> Option<String> {
            let items = w.item(c, m)?["inner"]["module"]["items"].as_array()?;
            let public: Vec<(&Value, &Value)> = items.iter().filter_map(|i| Some((i, w.item(c, i)?))).filter(|x| x.1["visibility"] == "public").collect();
            for (i, x) in &public {
                if c == target.0 && **i == target.1 { return Some(format!("{at}::{}", x["name"].as_str()?)); }
                let u = &x["inner"]["use"];
                if u["is_glob"] == false && w.resolve(c, &u["id"]).as_ref() == Some(target) { return Some(format!("{at}::{}", u["name"].as_str()?)); }
            }
            if depth == 0 { return None; }
            public.iter().find_map(|(i, x)| {
                if x["inner"].get("module").is_some() { return find(w, c, i, target, &format!("{at}::{}", x["name"].as_str()?), depth - 1); }
                let u = &x["inner"]["use"];
                let (c, i) = w.resolve(c, &u["id"])?;
                w.item(c, &i)?["inner"].get("module")?;
                let at = if u["is_glob"] == true { at.to_string() } else { format!("{at}::{}", u["name"].as_str()?) };
                find(w, c, &i, target, &at, depth - 1)
            })
        }
        std::iter::once((self.krate.clone(), self.root)).chain(self.w.direct())
            .find_map(|(n, c)| find(self.w, c, &self.w.doc(c)?["root"], target, &n, 4))
    }

    fn function(&mut self, c: usize, it: &Value, path: String, callee: String, o: Option<&Owner>, base: HashMap<String, Value>) {
        match self.inst.get(&path).cloned() {
            Some(l) => for s in l { self.function_as(c, it, format!("{path}<{s}>"), callee.clone(), o, base.clone(), Some(split_top(&s).iter().map(|x| parse_ty(x)).collect())); },
            None => self.function_as(c, it, path, callee, o, base, None),
        }
    }
    fn function_as(&mut self, c: usize, it: &Value, path: String, callee: String, o: Option<&Owner>, base: HashMap<String, Value>, given: Option<Vec<Value>>) {
        let f = &it["inner"]["function"];
        let sig = &f["sig"];
        let empty = vec![];
        let ins = sig["inputs"].as_array().unwrap_or(&empty);
        let text = format!("{}fn({}){}", if f["header"]["is_async"] == true { "async " } else { "" },
            ins.iter().map(|p| if p[0] == "self" { show(&p[1]).replace("Self", "self") } else { format!("{}: {}", p[0].as_str().unwrap_or("_"), show(&p[1])) }).collect::<Vec<_>>().join(", "),
            if sig["output"].is_null() { String::new() } else { format!(" -> {}", show(&sig["output"])) });
        if f["header"]["is_unsafe"] == true { return self.push(path, text, it, Err("unsafe fn: wrap it in a glue crate".into())); }
        let mut is_async = f["header"]["is_async"] == true;
        let mut output = sig["output"].clone();
        if let Some(p) = output.get("resolved_path") {
            // Futures that borrow their arguments are awaited in place; owned ones stay handles with `::await`.
            if let Some(t) = self.w.future_output(c, &p["id"]).filter(|_| self.w.may_borrow(c, &p["id"])) {
                is_async = true;
                output = t;
            }
        } else if let Some(t) = output["impl_trait"].as_array().and_then(|b| b.iter().find_map(|b| {
            let t = &b["trait_bound"]["trait"];
            if last(t["path"].as_str()?) != "Future" { return None; }
            t["args"]["angle_bracketed"]["constraints"][0]["binding"]["equality"]["type"].as_object().map(|o| Value::Object(o.clone()))
        })) { is_async = true; output = t; }
        let mut lts = BTreeSet::new();
        let mut cands: Vec<(String, Vec<Value>)> = vec![];
        let ps = f["generics"]["params"].as_array().unwrap_or(&empty);
        for p in ps {
            let n = p["name"].as_str().unwrap_or("").to_string();
            if p["kind"].get("lifetime").is_some() { lts.insert(n); continue; }
            if p["kind"]["type"]["is_synthetic"] == true { continue; }
            let Some(t) = p["kind"].get("type") else { return self.push(path, text, it, Err("const generic".into())) };
            let mut b: Vec<Value> = t["bounds"].as_array().cloned().unwrap_or_default();
            for wp in f["generics"]["where_predicates"].as_array().unwrap_or(&empty) {
                if wp["bound_predicate"]["type"]["generic"] == n.as_str() { b.extend(wp["bound_predicate"]["bounds"].as_array().cloned().unwrap_or_default()); }
            }
            let fixed = given.as_ref().and_then(|g| g.get(cands.len()).cloned());
            cands.push((n, match fixed { Some(t) => vec![t], None => self.candidates(c, &b) }));
        }
        let mut g0 = base;
        for (i, p) in ins.iter().enumerate() { if let Some(b) = p[1].get("impl_trait") { cands.push((format!("impl#{i}"), self.candidates(c, b.as_array().unwrap()))); } }
        let rounds = cands.iter().map(|c| c.1.len()).product::<usize>().clamp(1, 36);
        let mut made = vec![];
        let mut why = String::from("no conversion");
        for r in 0..rounds {
            let mut q = r;
            for (n, cs) in &cands { g0.insert(n.clone(), cs[q % cs.len()].clone()); q /= cs.len(); }
            // Candidates may mention sibling parameters (for example an iterator's item type).
            for _ in 0..2 { let snap = g0.clone(); for (n, _) in &cands { let t = subst(&snap[n], &snap); g0.insert(n.clone(), t); } }
            let env = Env::new(self.w, c, g0.clone(), lts.clone(), o.map(|o| o.expr.clone()));
            let named: Vec<_> = cands.iter().filter(|c| !c.0.starts_with("impl#")).map(|x| spell(self.w, c, &g0[&x.0])).collect();
            let callee = if named.iter().any(|n| n != "_") { format!("{callee}::<{}>", named.join(", ")) } else { callee.clone() };
            match self.one(&env, ins, &output, &callee, is_async) {
                Ok(mut v) => {
                    if !cands.is_empty() {
                        let s = cands.iter().filter(|c| kind(&g0[&c.0]).0 != "callback").map(|c| format!("{}={}", c.0, show(&g0[&c.0]))).collect::<Vec<_>>().join(", ");
                        v.note = format!("{} {s}", v.note).trim().into();
                    }
                    made.push(v)
                }
                Err(e) => why = e,
            }
        }
        let r = if made.is_empty() { Err(why) } else { Ok(made) };
        self.push(path, text, it, r);
    }

    fn one(&self, env: &Env, ins: &[Value], output: &Value, callee: &str, is_async: bool) -> R<Variant> {
        let mut life = Life::default();
        env.lifetimes(&env.norm(output), &mut life);
        let mut a = Args::default();
        let mut es = vec![];
        for (i, p) in ins.iter().enumerate() {
            let t = if p[1].get("impl_trait").is_some() { env.generics[&format!("impl#{i}")].clone() } else { p[1].clone() };
            es.push(env.param(&t, p[0].as_str().unwrap_or("arg"), &mut a, &life)?);
        }
        let binds: String = es.iter().enumerate().map(|(i, e)| format!("let p{i} = {e}; ")).collect();
        let call = format!("{callee}({})", (0..es.len()).map(|i| format!("p{i}")).collect::<Vec<_>>().join(", "));
        let ret = env.ret(output, "r")?;
        let borrows = if life.elided || !life.named.is_empty() { "borrows" } else { "" };
        let body = if is_async { format!("{binds}let r = run({call}); {ret}") } else { format!("{binds}let r = {call}; {ret}") };
        Ok(variant(a, body, borrows.into()))
    }
}

fn variant(a: Args, body: String, note: String) -> Variant {
    let params = (0..a.words.len()).map(|i| format!("a{i}: u64")).collect::<Vec<_>>().join(", ");
    let d = if a.handles.len() > 1 { format!("distinct(&[{}]); ", a.handles.iter().map(|(w, m)| format!("({w}, {m})")).collect::<Vec<_>>().join(", ")) } else { String::new() };
    Variant { body: format!("{d}let mut src = Src::default(); {} {body}", a.setup.join(" ")), words: a.words, params, note }
}

fn std_trait(n: &str) -> String {
    let m = match n {
        "Clone" => "clone", "Default" => "default", "Iterator" | "DoubleEndedIterator" | "ExactSizeIterator" | "Extend" => "iter", "FromStr" => "str",
        "PartialEq" | "PartialOrd" | "Ord" => "cmp", "From" | "TryFrom" | "AsRef" => "convert", "Read" | "Write" | "Seek" | "BufRead" => "io", _ => "ops",
    };
    format!("std::{m}::{n}")
}

impl Gen<'_> {
/// Concrete types to try for a generic parameter, judged by its bounds; rustc has the final say.
fn candidates(&self, home: usize, bounds: &[Value]) -> Vec<Value> {
    let krate = &self.krate;
    let string = || named("String", &[]);
    let bytes = || named("Vec", &[prim("u8")]);
    for b in bounds {
        let t = &b["trait_bound"]["trait"];
        let n = last(t["path"].as_str().unwrap_or(""));
        let par = &t["args"]["parenthesized"];
        if matches!(n, "Fn" | "FnMut" | "FnOnce") { return vec![json!({"callback": {"inputs": par["inputs"], "output": par["output"]}})]; }
        let ta = type_args(t);
        let c = &t["args"]["angle_bracketed"]["constraints"];
        let item = c.as_array().into_iter().flatten().find(|c| c["name"] == "Item").map(|c| c["binding"]["equality"]["type"].clone());
        match n {
            "IntoIterator" | "Iterator" => {
                let e = item.unwrap_or(prim("u64"));
                let v = named("Vec", &[e]);
                return if n == "Iterator" { vec![named("std::vec::IntoIter", &[])] } else { vec![v] };
            }
            "Read" | "BufRead" | "Seek" => return vec![named("std::io::Cursor", &[bytes()])],
            "Into" if ta.len() == 1 => return match kind(&ta[0]) {
                ("resolved_path", p) if last(p["path"].as_str().unwrap_or("")) == "Option" => vec![type_args(p)[0].clone()],
                ("resolved_path", p) if last(p["path"].as_str().unwrap_or("")) == "Cow" => vec![string(), bytes()],
                _ => {
                    let r = |t| json!({"borrowed_ref": {"lifetime": null, "is_mutable": false, "type": t}});
                    vec![r(prim("str")), r(json!({"slice": prim("u8")})), string(), bytes(), prim("u64"), ta[0].clone()]
                }
            },
            "Deserialize" | "DeserializeOwned" | "Serialize" => {
                let j = self.w.direct().iter().any(|d| d.0 == "serde_json") && krate != "toml";
                return vec![named(&if j { "serde_json::Value".into() } else { format!("{krate}::Value") }, &[])];
            }
            "AsRef" | "Borrow" if ta.len() == 1 && ta[0].get("slice").is_some() => return vec![bytes()],
            "AsRef" | "Borrow" | "ToString" | "Display" => return vec![string(), bytes()],
            _ => {
                let Some((d, id)) = self.w.resolve(home, &t["id"]) else { continue };
                let Some(tr) = self.w.item(d, &id) else { continue };
                let mut v: Vec<Value> = tr["inner"]["trait"]["implementations"].as_array().into_iter().flatten().filter_map(|i| self.w.item(d, i))
                    .map(|i| &i["inner"]["impl"]).filter(|i| i["blanket_impl"].is_null() && !i["for"].to_string().contains("\"generic\""))
                    .map(|i| { let mut f = i["for"].clone(); if let Some(r) = f.get_mut("borrowed_ref") { r["lifetime"] = Value::Null; } if d == home { f } else { unbind(&f) } })
                    .filter(|f| matches!(kind(f).0, "primitive" | "resolved_path" | "borrowed_ref" | "tuple") && *f != prim("str")).collect();
                let rank = |f: &Value| match kind(f) { ("borrowed_ref", r) if r["type"]["primitive"] == "str" => 0, ("primitive", p) if p == "usize" => 1, ("primitive", _) => 2, ("tuple", _) => 3, ("resolved_path", _) => 4, _ => 5 };
                v.sort_by_key(rank);
                v.truncate(8);
                if !v.is_empty() { return v; }
            }
        }
    }
    vec![string(), prim("u64"), prim("usize"), prim("i64"), bytes()]
}
}
