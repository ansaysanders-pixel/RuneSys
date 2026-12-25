//! Enumerates the public API of a crate and produces candidate shims.
use crate::types::*;
use crate::world::{key, World};
use serde_json::{json, Value};
use std::cell::RefCell;
use std::collections::{BTreeSet, HashMap, HashSet};

pub struct Api {
    pub def: String,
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
    /// Trait methods with no directly bound implementor: (crate name, root, home, trait id, path).
    traits: Vec<(String, usize, usize, Value, String)>,
    impl_cache: RefCell<HashMap<(usize, String), Vec<Value>>>,
}

const STD_TRAITS: &[&str] = &["Clone", "Default", "Iterator", "DoubleEndedIterator", "ExactSizeIterator", "FromStr", "PartialEq", "PartialOrd", "Ord",
    "Add", "Sub", "Mul", "Div", "Rem", "Neg", "Not", "BitAnd", "BitOr", "BitXor", "Shl", "Shr", "AddAssign", "SubAssign", "MulAssign", "DivAssign",
    "From", "TryFrom", "AsRef", "Deref", "DerefMut", "Extend", "Read", "Write", "Seek", "BufRead"];

struct Owner<'a> { ty: String, expr: String, self_ty: Value, item: &'a Value, krate: usize, generics: HashMap<String, Value> }

impl<'w> Gen<'w> {
    pub fn new(w: &'w World, inst: HashMap<String, Vec<String>>) -> Self {
        Gen { w, inst, out: vec![], seen: Default::default(), names: Default::default(), krate: String::new(), root: 0, traits: vec![], impl_cache: Default::default() }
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
    /// Replaces trait listings: methods already callable through a type are dropped, the rest
    /// are bound on one type that implements the trait.
    pub fn finish(&mut self) {
        let done: HashSet<String> = self.out.iter().flat_map(|a| &a.variants).filter_map(|v| { let (t, m) = v.body.split_once(" as ")?.1.split_once(">::")?; Some(format!("{}::{}", last(t.split('<').next()?), m.split(['(', ':']).next()?)) }).collect();
        self.out.retain(|a| !(a.reason.starts_with("trait method") && { let mut p = a.path.rsplit("::"); let m = p.next().unwrap(); done.contains(&format!("{}::{m}", p.next().unwrap_or(""))) }));
        for (krate, root, c, id, full) in std::mem::take(&mut self.traits) {
            let open: HashSet<String> = self.out.iter().filter(|a| a.reason.starts_with("trait method") && a.path.rsplit_once("::").is_some_and(|p| p.0 == full)).map(|a| a.path.clone()).collect();
            if open.is_empty() { continue; }
            self.krate = krate;
            self.root = root;
            let tr = json!({"path": last(&full), "id": id});
            let Some(me) = self.implementors(c, &tr, 0).into_iter().next() else { continue };
            let expr = spell(self.w, c, &me);
            let Some(it) = self.w.item(c, &id) else { continue };
            let t = &it["inner"]["trait"];
            let mut g = HashMap::from([("Self".to_string(), me.clone())]);
            let mut targs = vec![];
            for p in t["generics"]["params"].as_array().into_iter().flatten().filter(|p| p["kind"].get("type").is_some()) {
                let d = &p["kind"]["type"]["default"];
                let v = if d.is_null() { self.by_bounds(c, p["kind"]["type"]["bounds"].as_array().map(|b| &b[..]).unwrap_or(&[]), 0).unwrap_or_else(|| prim("u64")) } else { subst(d, &g) };
                targs.push(spell(self.w, c, &v));
                g.insert(p["name"].as_str().unwrap().into(), v);
            }
            if let Some(i) = assoc(&me, "Item") { g.insert("Self::Item".into(), i); }
            let tpath = if targs.is_empty() { full.clone() } else { format!("{full}<{}>", targs.join(", ")) };
            let ow = Owner { ty: full.clone(), expr: expr.clone(), self_ty: me, item: t, krate: c, generics: g.clone() };
            self.out.retain(|a| !open.contains(&a.path));
            for m in t["items"].as_array().into_iter().flatten().filter_map(|m| self.w.item(c, m)) {
                let path = format!("{full}::{}", m["name"].as_str().unwrap_or(""));
                if !open.contains(&path) { continue; }
                self.names.remove(&path);
                self.function(c, m, path.clone(), format!("<{expr} as {tpath}>::{}", last(&path)), Some(&ow), g.clone());
            }
        }
    }
    /// Types known to implement a trait, most convenient first. Generic impls are filled in from their bounds.
    fn implementors(&self, c: usize, tr: &Value, depth: u8) -> Vec<Value> {
        let Some((d, id)) = (if tr["id"].is_null() { None } else { self.w.resolve(c, &tr["id"]) }) else { return vec![] };
        let k = (d, key(&id));
        if let Some(v) = self.impl_cache.borrow().get(&k) { return v.clone(); }
        if depth > 3 { return vec![]; }
        self.impl_cache.borrow_mut().insert(k.clone(), vec![]);
        let name = last(tr["path"].as_str().unwrap_or("")).to_string();
        let mut found: Vec<(u8, Value)> = vec![];
        for (s, doc) in self.w.loaded() {
            for i in doc["index"].as_object().into_iter().flatten().map(|x| x.1) {
                let im = &i["inner"]["impl"];
                if im.is_null() || im["is_synthetic"] == true || im["is_negative"] == true || last(im["trait"]["path"].as_str().unwrap_or("")) != name { continue; }
                if self.w.resolve(s, &im["trait"]["id"]).as_ref() != Some(&(d, id.clone())) { continue; }
                let mut g = HashMap::new();
                let gs = &im["generics"];
                let lens: Vec<&str> = gs["params"].as_array().into_iter().flatten().filter(|p| p["kind"].get("const").is_some()).filter_map(|p| p["name"].as_str()).collect();
                for p in gs["params"].as_array().into_iter().flatten().filter(|p| p["kind"].get("type").is_some()) {
                    let n = p["name"].as_str().unwrap_or("");
                    let b = bounds_of(gs, n);
                    g.insert(n.to_string(), self.by_bounds(s, &b, depth + 1).unwrap_or_else(|| prim("u64")));
                }
                let mut t = self.w.export(s, &subst(&im["for"], &g));
                fix_lens(&mut t, &lens);
                if let Some(r) = t.get_mut("borrowed_ref") { r["lifetime"] = Value::Null; }
                let text = spell(self.w, s, &t);
                if hole(&text) { continue; }
                let local = |t: &Value| t["resolved_path"]["path"].as_str().is_some_and(|p| matches!(p, "String" | "Vec" | "Box" | "Option" | "Result") || p.contains("::"));
                let rank = match kind(&t).0 {
                    "resolved_path" if !local(&t) => continue,
                    "primitive" if t["primitive"] == "u64" => 0,
                    "resolved_path" if g.is_empty() => 0,
                    "primitive" => 1,
                    "resolved_path" => 2,
                    "slice" => 3,
                    "array" => 4,
                    "tuple" => 5,
                    "borrowed_ref" => 6,
                    _ => continue,
                };
                found.push((rank, t));
            }
        }
        found.sort_by_key(|f| (f.0, f.1["primitive"] != "u64", show(&f.1)));
        found.dedup();
        let v: Vec<Value> = found.into_iter().map(|f| f.1).take(8).collect();
        self.impl_cache.borrow_mut().insert(k, v.clone());
        v
    }

    fn push(&mut self, path: String, sig: String, item: &Value, r: R<Vec<Variant>>) {
        let def = format!("{}:{}", path.split(['<', '#']).next().unwrap(), key(&item["id"]));
        self.push_def(def, path, sig, item, r)
    }
    fn push_def(&mut self, def: String, path: String, sig: String, item: &Value, r: R<Vec<Variant>>) {
        let n = self.names.entry(path.clone()).or_insert(0);
        *n += 1;
        let path = if *n > 1 { format!("{path}#{n}") } else { path };
        let doc = item["docs"].as_str().unwrap_or("").lines().next().unwrap_or("").to_string();
        let (variants, reason) = match r { Ok(v) => (v, String::new()), Err(e) => (vec![], e) };
        self.out.push(Api { def, krate: self.krate.clone(), path, sig, doc, variants, reason });
    }

    fn visit(&mut self, c: usize, id: &Value, path: &str, rename: Option<&str>) {
        let Some((c, id)) = self.w.resolve(c, id) else { return };
        let Some(it) = self.w.item(c, &id) else { return };
        let (k, v) = kind(&it["inner"]);
        let full = match (rename, it["name"].as_str()) { (Some(r), _) => format!("{path}::{r}"), (None, Some(n)) => format!("{path}::{n}"), _ => path.to_string() };
        if !matches!(k, "module" | "use") { self.w.names.borrow_mut().entry((c, key(&id))).or_insert_with(|| full.clone()); }
        // typenum is type-level arithmetic: its names are needed, its items have nothing to call.
        if self.w.lib(c) == "typenum" && !matches!(k, "module" | "use") { return; }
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
                            if matches!(kind(&it2["inner"]).0, "struct" | "enum") && !type_args(p).is_empty() { self.ty(c2, &i2, it2, full, Some(type_args(p).iter().map(|t| if c2 == c { t.clone() } else { self.w.export(c, t) }).collect())); }
                        }
                    }
                }
            }
            "trait" => {
                if !self.seen.insert((c, key(&id))) { return; }
                self.traits.push((self.krate.clone(), self.root, c, id.clone(), full.clone()));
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
                    // Pick a type that satisfies the bounds; plain words when there are none.
                    let mut a: Vec<Value> = tps.iter().map(|p| { let d = &p["kind"]["type"]["default"]; if d.is_null() { self.exemplar(c, v, p["name"].as_str().unwrap()) } else { d.clone() } }).collect();
                    let g: HashMap<String, Value> = tps.iter().zip(&a).map(|(p, t)| (p["name"].as_str().unwrap().to_string(), t.clone())).collect();
                    a = a.iter().map(|t| subst(t, &g)).collect();
                    let l = format!("{full}<{}>", a.iter().zip(&d).filter(|x| x.1.is_null()).map(|x| spell(self.w, c, x.0)).collect::<Vec<_>>().join(", "));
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
    /// A concrete type meeting the bounds that a type and its impls put on parameter `name`.
    fn exemplar(&self, c: usize, v: &Value, name: &str) -> Value {
        let mut bounds: Vec<Value> = vec![];
        let mut gather = |g: &Value, n: &str| bounds.extend(bounds_of(g, n));
        gather(&v["generics"], name);
        let at = v["generics"]["params"].as_array().unwrap().iter().filter(|p| p["kind"].get("type").is_some()).position(|p| p["name"] == name).unwrap_or(0);
        for i in v["impls"].as_array().into_iter().flatten().filter_map(|i| self.w.item(c, i)) {
            let im = &i["inner"]["impl"];
            if im["is_synthetic"] == true || !im["blanket_impl"].is_null() { continue; }
            if let Some(n) = type_args(&im["for"]["resolved_path"]).get(at).and_then(|t| t["generic"].as_str()) { gather(&im["generics"], n); }
        }
        self.by_bounds(c, &bounds, 0).unwrap_or_else(|| prim("u64"))
    }
    /// Stand-ins for the traits that third-party generics are usually bounded by.
    fn by_bounds(&self, c: usize, bounds: &[Value], depth: u8) -> Option<Value> {
        let has = |n: &str| self.w.direct().iter().any(|d| d.0 == n);
        let words = || named("std::vec::IntoIter", &[prim("u64")]);
        let res = || named("Result", &[prim("u64"), named("String", &[])]);
        let bytes = || named("Vec", &[prim("u8")]);
        let mut best: Option<(u8, Value)> = None;
        for b in bounds {
            let t = &b["trait_bound"]["trait"];
            let par = &t["args"]["parenthesized"];
            let n = last(t["path"].as_str().unwrap_or(""));
            let r = match n {
                "Fn" | "FnMut" | "FnOnce" => (9, box_fn(par["inputs"].as_array().cloned().unwrap_or_default(), par["output"].clone())),
                "IndexedParallelIterator" | "ParallelIterator" if has("rayon") => (8, named("rayon::vec::IntoIter", &[prim("u64")])),
                "IntoParallelIterator" => (7, named("Vec", &[prim("u64")])),
                "TryStream" if has("futures") => (8, named("futures::stream::Iter", &[named("std::vec::IntoIter", &[res()])])),
                "Stream" | "FusedStream" if has("futures") => (7, named("futures::stream::Iter", &[words()])),
                "Sink" if has("futures") => (6, named("futures::sink::Drain", &[prim("u64")])),
                "TryFuture" => (8, named("std::future::Ready", &[res()])),
                "Future" | "FusedFuture" => (7, named("std::future::Ready", &[prim("u64")])),
                "AsyncBufRead" | "AsyncRead" | "AsyncWrite" | "AsyncSeek" if has("tokio") && self.krate != "futures" => match n { "AsyncBufRead" => (8, named("tokio::io::BufReader", &[named("tokio::io::DuplexStream", &[])])), _ => (7, named("tokio::io::DuplexStream", &[])) },
                "AsyncBufRead" | "AsyncRead" | "AsyncWrite" | "AsyncSeek" if has("futures") => (7, named("futures::io::Cursor", &[bytes()])),
                "BufRead" | "Read" | "Write" | "Seek" => (6, named("std::io::Cursor", &[bytes()])),
                "Buf" if has("bytes") => (6, named("bytes::Bytes", &[])),
                "BufMut" if has("bytes") => (6, named("bytes::BytesMut", &[])),
                "Iterator" | "DoubleEndedIterator" | "ExactSizeIterator" | "FusedIterator" => (6, words()),
                "IntoIterator" => (5, words()),
                "Digest" | "FixedOutput" | "OutputSizeUser" | "CoreProxy" if has("sha2") => (5, named("sha2::Sha256", &[])),
                "RngCore" | "Rng" | "BlockRngCore" if has("rand") => (5, named("rand::rngs::StdRng", &[])),
                "Float" | "FloatCore" | "Real" => (5, prim("f64")),
                "Signed" => (4, prim("i64")),
                "SampleBorrow" => match type_args(t).first() { Some(t) => (4, t.clone()), None => continue },
                "Distribution" if has("rand") => (5, named("rand::distributions::Standard", &[])),
                "BuildHasher" => (4, named("std::collections::hash_map::RandomState", &[])),
                "RangeBounds" => (4, named("std::ops::Range", &[type_args(t).first().cloned().unwrap_or(prim("usize"))])),
                "ArrayLength" => match self.w.resolve(c, &t["id"]).and_then(|h| self.trait_path(&h)) { Some(p) => (9, named(&format!("{}typenum::U16", p.trim_end_matches("ArrayLength")), &[])), None => continue },
                "BufferKindUser" | "FixedOutputCore" | "UpdateCore" if has("sha2") => (9, named("<sha2::Sha256 as sha2::digest::core_api::CoreProxy>::Core", &[])),
                "VariableOutputCore" if has("sha2") => (10, named("sha2::Sha256VarCore", &[])),
                "Clone" | "Copy" | "Debug" | "Display" | "Default" | "PartialEq" | "Eq" | "Hash" | "PartialOrd" | "Ord" | "Send" | "Sync" | "Sized" | "Into" | "From" | "AsRef" | "Borrow" | "ToString" => continue,
                _ => match self.implementors(c, t, depth).into_iter().find(|t| matches!(kind(t).0, "resolved_path" | "primitive" | "array")) { Some(t) => (3, t), None => continue },
            };
            if best.as_ref().is_none_or(|b| b.0 < r.0) { best = Some(r); }
        }
        best.map(|b| b.1)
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
        // Blanket trait methods mention Self::Item and friends, which other impls define.
        let mut shared: HashMap<String, Value> = HashMap::new();
        for im in o.item["impls"].as_array().into_iter().flatten().filter_map(|i| self.w.item(c, i)).map(|i| &i["inner"]["impl"]).filter(|i| i["blanket_impl"].is_null()) {
            let mut g = o.generics.clone();
            for (m, t) in type_args(&im["for"]["resolved_path"]).iter().zip(&type_args(&o.self_ty["resolved_path"])) { if let Some(n) = m["generic"].as_str() { g.insert(n.into(), t.clone()); } }
            for i in im["items"].as_array().into_iter().flatten().filter_map(|i| self.w.item(c, i)) {
                if let (Some(t), Some(n)) = (i["inner"].get("assoc_type"), i["name"].as_str()) { if matches!(n, "Item" | "Output" | "Ok" | "Error" | "Iter" | "Err") { shared.entry(format!("Self::{n}")).or_insert_with(|| subst(&t["type"], &g)); } }
            }
        }
        for iid in o.item["impls"].as_array().cloned().unwrap_or_default() {
            let Some(im) = self.w.item(c, &iid) else { continue };
            let im = &im["inner"]["impl"];
            if im["is_synthetic"] == true ||  im["is_negative"] == true { continue; }
            let blanket = !im["blanket_impl"].is_null();
            if !blanket && im["for"].get("resolved_path").is_none() { continue; }
            let mut g = o.generics.clone();
            if blanket { for (k, t) in &shared { g.insert(k.clone(), t.clone()); } }
            if let (true, Some(n)) = (blanket, im["blanket_impl"]["generic"].as_str()) { g.insert(n.into(), o.self_ty.clone()); }
            // Bind the impl's own parameter names to the chosen instantiation.
            let (mine, theirs) = (type_args(&im["for"]["resolved_path"]), type_args(&o.self_ty["resolved_path"]));
            let mut bound: HashSet<&str> = HashSet::new();
            for (m, t) in mine.iter().zip(&theirs) { if let Some(n) = m["generic"].as_str() { g.insert(n.into(), t.clone()); bound.insert(n); } }
            // Parameters the type does not fix (`impl<U> PartialEq<U> for ..`) get a stand-in of their own.
            for p in im["generics"]["params"].as_array().into_iter().flatten().filter(|p| !blanket && p["kind"].get("type").is_some()) {
                let n = p["name"].as_str().unwrap_or("");
                if bound.contains(n) { continue; }
                let t = self.by_bounds(c, &bounds_of(&im["generics"], n), 0).unwrap_or_else(|| prim("u64"));
                g.insert(n.into(), t);
            }
            // An impl for one concrete instantiation is bound on exactly that instantiation.
            let special = (!blanket && mine.len() == theirs.len() && mine.iter().any(|m| m.get("generic").is_none())).then(|| {
                let a: Vec<Value> = mine.iter().map(|m| subst(&subst(m, &g), &g)).collect();
                if a.iter().zip(&theirs).all(|(a, t)| spell(self.w, c, a) == spell(self.w, c, t)) { return None; }
                let l: Vec<String> = a.iter().map(|t| spell(self.w, c, t)).collect();
                if l.iter().any(|t| hole(t)) { return None; }
                let base = o.expr.split('<').next().filter(|b| !b.is_empty())?;
                let mut st = o.self_ty.clone();
                let mut it = a.into_iter();
                for x in st["resolved_path"]["args"]["angle_bracketed"]["args"].as_array_mut()? { if x.get("type").is_some() { x["type"] = it.next()?; } }
                g.insert("Self".into(), st.clone());
                Some(Owner { ty: format!("{base}<{}>", l.join(", ")), expr: format!("{base}<{}>", l.join(", ")), self_ty: st, item: o.item, krate: c, generics: g.clone() })
            }).flatten();
            let o = special.as_ref().unwrap_or(o);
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
                let g = if mc == c { g.clone() } else { g.iter().map(|(k, v)| (k.clone(), self.w.export(c, v))).collect() };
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
            None => {
                self.function_as(c, it, path.clone(), callee.clone(), o, base.clone(), None);
                // `get<I: Index>` takes positions and keys alike: offer the text form under its own name.
                let ps: Vec<&Value> = it["inner"]["function"]["generics"]["params"].as_array().into_iter().flatten().filter(|p| p["kind"].get("type").is_some() && p["kind"]["type"]["is_synthetic"] != true).collect();
                if let [p] = ps[..] {
                    let b = bounds_of(&it["inner"]["function"]["generics"], p["name"].as_str().unwrap_or(""));
                    let both = b.iter().any(|b| {
                        let Some((d, id)) = self.w.resolve(c, &b["trait_bound"]["trait"]["id"]) else { return false };
                        let Some(t) = self.w.item(d, &id) else { return false };
                        let has = |n: &str| t["inner"]["trait"]["implementations"].as_array().into_iter().flatten().filter_map(|i| self.w.item(d, i)).any(|i| i["inner"]["impl"]["for"]["primitive"] == n);
                        has("str") && has("usize")
                    });
                    if both { self.function_as(c, it, format!("{path}<&str>"), callee, o, base, Some(vec![json!({"borrowed_ref": {"lifetime": null, "is_mutable": false, "type": prim("str")}})])); }
                }
            }
        }
    }
    fn function_as(&mut self, c: usize, it: &Value, path: String, callee: String, o: Option<&Owner>, base: HashMap<String, Value>, given: Option<Vec<Value>>) {
        // One definition may appear under many types; coverage counts it once.
        let def = format!("fn:{c}:{}", key(&it["id"]));
        let f = &it["inner"]["function"];
        let sig = &f["sig"];
        let empty = vec![];
        let ins = sig["inputs"].as_array().unwrap_or(&empty);
        let text = format!("{}fn({}){}", if f["header"]["is_async"] == true { "async " } else { "" },
            ins.iter().map(|p| if p[0] == "self" { show(&p[1]).replace("Self", "self") } else { format!("{}: {}", p[0].as_str().unwrap_or("_"), show(&p[1])) }).collect::<Vec<_>>().join(", "),
            if sig["output"].is_null() { String::new() } else { format!(" -> {}", show(&sig["output"])) });
        // Unsafe functions are callable, but only when the call site spells it out.
        let is_unsafe = f["header"]["is_unsafe"] == true;
        let (path, text) = if is_unsafe { (format!("unsafe {path}"), format!("unsafe {text}")) } else { (path, text) };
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
            let Some(t) = p["kind"].get("type") else { return self.push_def(def, path, text, it, Err("const generic".into())) };
            let mut b: Vec<Value> = t["bounds"].as_array().cloned().unwrap_or_default();
            for wp in f["generics"]["where_predicates"].as_array().unwrap_or(&empty) {
                if wp["bound_predicate"]["type"]["generic"] == n.as_str() { b.extend(wp["bound_predicate"]["bounds"].as_array().cloned().unwrap_or_default()); }
            }
            // `K: Borrow<Q>` and `Q: Equivalent<K>` both ask for the key type itself.
            let lender = f["generics"]["where_predicates"].as_array().into_iter().flatten().map(|w| &w["bound_predicate"])
                .find(|w| w["bounds"].as_array().into_iter().flatten().any(|b| { let t = &b["trait_bound"]["trait"]; last(t["path"].as_str().unwrap_or("")) == "Borrow" && type_args(t).first().is_some_and(|a| a["generic"] == n.as_str()) }))
                .map(|w| w["type"].clone())
                .or_else(|| b.iter().map(|b| &b["trait_bound"]["trait"]).find(|t| last(t["path"].as_str().unwrap_or("")) == "Equivalent").and_then(|t| type_args(t).first().cloned()));
            let fixed = lender.map(|t| subst(&t, &base)).filter(|t| t.get("generic").is_none()).or(given.as_ref().and_then(|g| g.get(cands.len()).cloned()));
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
            match self.one(&env, ins, &output, &callee, is_async, &cands.iter().map(|c| c.0.as_str()).collect::<Vec<_>>()) {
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
        self.push_def(def, path, text, it, r);
    }

    fn one(&self, env: &Env, ins: &[Value], output: &Value, callee: &str, is_async: bool, own: &[&str]) -> R<Variant> {
        let mut life = Life::default();
        env.lifetimes(&env.norm(output), &mut life);
        // Elision ties the result to `&self` alone, unless the result also carries a generic argument or an opaque type.
        let mut plain = Life { elided: false, named: life.named.clone() };
        let text = output.to_string();
        if !(ins.first().is_some_and(|p| p[0] == "self" && p[1].get("borrowed_ref").is_some()) && !is_async && !text.contains("\"impl_trait\"") && !text.contains("\"dyn_trait\"") && !own.iter().any(|n| text.contains(&format!("{{\"generic\":\"{n}\"}}")))) { plain.elided = life.elided; }
        let mut a = Args::default();
        let mut es = vec![];
        for (i, p) in ins.iter().enumerate() {
            let t = if p[1].get("impl_trait").is_some() { env.generics[&format!("impl#{i}")].clone() } else { p[1].clone() };
            es.push(env.param(&t, p[0].as_str().unwrap_or("arg"), &mut a, if i == 0 { &life } else { &plain })?);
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

/// Bounds on parameter `n`, inline and in `where` clauses.
fn bounds_of(g: &Value, n: &str) -> Vec<Value> {
    let inline = g["params"].as_array().into_iter().flatten().filter(|p| p["name"] == n).map(|p| &p["kind"]["type"]["bounds"]);
    let wheres = g["where_predicates"].as_array().into_iter().flatten().map(|w| &w["bound_predicate"]).filter(|w| w["type"]["generic"] == n).map(|w| &w["bounds"]);
    inline.chain(wheres).filter_map(|b| b.as_array()).flatten().cloned().collect()
}
/// Gives const generic array lengths a small concrete value.
fn fix_lens(t: &mut Value, names: &[&str]) {
    match t {
        Value::Object(m) => for (k, v) in m { if matches!(k.as_str(), "len" | "expr") && v.as_str().is_some_and(|s| names.contains(&s)) { *v = "4".into() } else { fix_lens(v, names) } },
        Value::Array(a) => a.iter_mut().for_each(|v| fix_lens(v, names)),
        _ => {}
    }
}
/// True when a spelling still has a type rustc would have to infer.
fn hole(t: &str) -> bool { t.split(|c: char| !c.is_alphanumeric() && c != '_').any(|w| w == "_") }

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
                return if n == "Iterator" { vec![named("std::vec::IntoIter", &type_args(&v["resolved_path"]))] } else { vec![v] };
            }
            "Read" | "BufRead" | "Seek" => return vec![named("std::io::Cursor", &[bytes()])],
            "Into" if ta.len() == 1 => return match kind(&ta[0]) {
                ("resolved_path", p) if last(p["path"].as_str().unwrap_or("")) == "Option" => vec![type_args(p)[0].clone()],
                ("resolved_path", p) if last(p["path"].as_str().unwrap_or("")) == "Cow" => vec![string(), bytes()],
                _ => {
                    let r = |t| json!({"borrowed_ref": {"lifetime": null, "is_mutable": false, "type": t}});
                    vec![r(prim("str")), r(json!({"slice": prim("u8")})), string(), bytes(), prim("u64"), json!({"borrowed_ref": {"lifetime": "'static", "is_mutable": false, "type": prim("str")}}), ta[0].clone()]
                }
            },
            "Deserialize" | "DeserializeOwned" | "Serialize" => {
                let j = self.w.direct().iter().any(|d| d.0 == "serde_json") && krate != "toml";
                return vec![named(&if j { "serde_json::Value".into() } else { format!("{krate}::Value") }, &[])];
            }
            "AsRef" | "Borrow" if ta.len() == 1 && ta[0].get("slice").is_some() => return vec![bytes()],
            "AsRef" | "Borrow" | "ToString" | "Display" => return vec![string(), bytes()],
            _ => {
                const NAMED: &[&str] = &["SampleBorrow", "Distribution", "RangeBounds", "BuildHasher", "ArrayLength"];
                let std_like = self.w.resolve(home, &t["id"]).is_none() || NAMED.contains(&n) || matches!(n, "IntoParallelIterator" | "ParallelIterator" | "IndexedParallelIterator" | "TryStream" | "Stream" | "FusedStream" | "Sink" | "TryFuture" | "AsyncBufRead" | "AsyncRead" | "AsyncWrite" | "AsyncSeek" | "Buf" | "BufMut" | "Digest" | "RngCore" | "Rng" | "Float" | "FloatCore" | "Real" | "Signed" | "BlockRngCore" | "FixedOutput" | "OutputSizeUser" | "CoreProxy" | "FusedFuture");
                if std_like { if let Some(t) = self.by_bounds(home, std::slice::from_ref(b), 0) { return vec![t]; } }
                let Some((d, id)) = self.w.resolve(home, &t["id"]) else { continue };
                let Some(tr) = self.w.item(d, &id) else { continue };
                let mut v: Vec<Value> = tr["inner"]["trait"]["implementations"].as_array().into_iter().flatten().filter_map(|i| self.w.item(d, i))
                    .map(|i| &i["inner"]["impl"]).filter(|i| i["blanket_impl"].is_null() && !i["for"].to_string().contains("\"generic\""))
                    .map(|i| { let mut f = i["for"].clone(); if let Some(r) = f.get_mut("borrowed_ref") { r["lifetime"] = Value::Null; } if d == home { f } else { self.w.export(d, &f) } })
                    .filter(|f| matches!(kind(f).0, "primitive" | "resolved_path" | "borrowed_ref" | "tuple") && *f != prim("str")).collect();
                let rank = |f: &Value| match kind(f) { ("borrowed_ref", r) if r["type"]["primitive"] == "str" => 0, ("primitive", p) if p == "usize" => 1, ("primitive", _) => 2, ("tuple", _) => 3, ("resolved_path", _) => 4, _ => 5 };
                v.sort_by_key(rank);
                v.truncate(8);
                if v.is_empty() { v = self.implementors(home, t, 0).into_iter().filter(|t| kind(t).0 != "slice").collect(); }
                if !v.is_empty() {
                    if n.starts_with("Into") { v.push(json!({"borrowed_ref": {"lifetime": "'static", "is_mutable": false, "type": prim("str")}})); v.push(string()); }
                    return v;
                }
            }
        }
    }
    vec![string(), prim("u64"), prim("usize"), prim("i64"), bytes()]
}
}
