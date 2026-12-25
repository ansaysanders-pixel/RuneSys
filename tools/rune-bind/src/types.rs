//! Maps rustdoc JSON types to the u64-word ABI understood by RuneSys `xcall`.
use crate::world::World;
use serde_json::{json, Value};
use std::collections::{BTreeSet, HashMap};

pub type R<T> = Result<T, String>;

#[derive(Clone)]
pub struct Env<'w> {
    pub w: &'w World,
    pub krate: usize,
    pub generics: HashMap<String, Value>,
    pub fn_lifetimes: BTreeSet<String>,
    pub self_expr: Option<String>,
}

#[derive(Default)]
pub struct Life { pub elided: bool, pub named: BTreeSet<String> }

#[derive(Default)]
pub struct Args {
    pub words: Vec<String>,
    pub setup: Vec<String>,
    pub handles: Vec<(String, bool)>,
}
impl Args {
    fn word(&mut self, what: &str) -> String {
        self.words.push(what.into());
        format!("a{}", self.words.len() - 1)
    }
}

pub fn kind(t: &Value) -> (&str, &Value) {
    match t.as_object().and_then(|o| o.iter().next()) {
        Some((k, v)) => (k.as_str(), v),
        None => (t.as_str().unwrap_or(""), &Value::Null),
    }
}
pub fn last(p: &str) -> &str { p.rsplit("::").next().unwrap_or(p) }
pub fn type_args(p: &Value) -> Vec<Value> {
    p["args"]["angle_bracketed"]["args"].as_array().into_iter().flatten()
        .filter_map(|a| a.get("type").cloned()).collect()
}
pub fn prim(s: &str) -> Value { json!({ "primitive": s }) }
pub fn named(s: &str, args: &[Value]) -> Value {
    let a: Vec<_> = args.iter().map(|t| json!({ "type": t })).collect();
    json!({"resolved_path": {"path": s, "id": null, "args": {"angle_bracketed": {"args": a, "constraints": []}}}})
}
fn is_text(n: &str) -> bool { matches!(n, "String" | "PathBuf" | "OsString") }
fn owned_text(n: &str) -> &'static str { match n { "PathBuf" => "std::path::PathBuf", "OsString" => "std::ffi::OsString", _ => "String" } }
/// `GenericArray<u8, N>` from generic-array and `Array<u8, N>` from hybrid-array.
fn is_byte_array(p: &Value) -> bool {
    matches!(last(p["path"].as_str().unwrap_or("")), "GenericArray" | "Array") && type_args(p).first().is_some_and(|t| t["primitive"] == "u8")
}
fn c_type(n: &str) -> Option<&'static str> {
    Some(match n { "c_int" => "i32", "c_uint" => "u32", "c_uchar" => "u8", "c_schar" => "i8", "c_short" => "i16", "c_ushort" => "u16", "c_longlong" => "i64", "c_ulonglong" => "u64", _ => return None })
}
fn is_num(p: &str) -> bool { matches!(p, "u8"|"u16"|"u32"|"u64"|"usize"|"i8"|"i16"|"i32"|"i64"|"isize"|"f32"|"f64") }

/// Rust source spelling, used for documentation and explicit instantiations.
pub fn show(t: &Value) -> String {
    let (k, v) = kind(t);
    match k {
        "primitive" | "generic" => v.as_str().unwrap_or("?").into(),
        "borrowed_ref" => format!("&{}{}", if v["is_mutable"] == true { "mut " } else { "" }, show(&v["type"])),
        "slice" => format!("[{}]", show(v)),
        "array" => format!("[{}; {}]", show(&v["type"]), v["len"].as_str().unwrap_or("?")),
        "tuple" => format!("({})", v.as_array().unwrap().iter().map(show).collect::<Vec<_>>().join(", ")),
        "resolved_path" => {
            let a = type_args(v);
            let p = v["path"].as_str().unwrap_or("?");
            if a.is_empty() { p.into() } else { format!("{p}<{}>", a.iter().map(show).collect::<Vec<_>>().join(", ")) }
        }
        "impl_trait" => format!("impl {}", v.as_array().into_iter().flatten()
            .filter_map(|b| b["trait_bound"]["trait"]["path"].as_str()).collect::<Vec<_>>().join(" + ")),
        "dyn_trait" => format!("dyn {}", v["traits"][0]["trait"]["path"].as_str().unwrap_or("?")),
        "qualified_path" => format!("{}::{}", show(&v["self_type"]), v["name"].as_str().unwrap_or("?")),
        _ => k.into(),
    }
}

/// Parses the small type grammar accepted in `[rust-inst]`.
pub fn parse_ty(s: &str) -> Value {
    let s = s.trim();
    if s == "()" { return json!({ "tuple": [] }); }
    if is_num(s) || matches!(s, "bool" | "char" | "str") { return prim(s); }
    if let Some(i) = s.strip_prefix('&') { return json!({"borrowed_ref": {"lifetime": "'static", "is_mutable": false, "type": parse_ty(i)}}); }
    match s.find('<') {
        Some(i) if s.ends_with('>') => named(&s[..i], &split_top(&s[i + 1..s.len() - 1]).iter().map(|x| parse_ty(x)).collect::<Vec<_>>()),
        _ => named(s, &[]),
    }
}
/// The signature inside `dyn Fn*(..)`, in the shape used for callbacks.
pub fn dyn_fn(t: &Value) -> Option<Value> {
    let tr = &t["dyn_trait"]["traits"][0]["trait"];
    if !matches!(last(tr["path"].as_str()?), "Fn" | "FnMut" | "FnOnce") { return None; }
    let p = tr["args"].get("parenthesized")?;
    Some(json!({"inputs": p["inputs"], "output": p["output"]}))
}
pub fn box_fn(inputs: Vec<Value>, output: Value) -> Value {
    named("Box", &[json!({"dyn_trait": {"traits": [{"trait": {"path": "Fn", "id": null, "args": {"parenthesized": {"inputs": inputs, "output": output}}}, "generic_params": []}], "lifetime": null}})])
}
/// Source text for a turbofish, or `_` when the spelling may not resolve from generated code.
pub fn spell(w: &World, c: usize, t: &Value) -> String {
    let spell = |t: &Value| spell(w, c, t);
    let (k, v) = kind(t);
    match k {
        "primitive" => show(t),
        "borrowed_ref" => format!("&{}{}", if v["is_mutable"] == true { "mut " } else { "" }, spell(&v["type"])),
        "resolved_path" if v["id"].is_null() || matches!(v["path"].as_str(), Some("String" | "Vec" | "Option" | "Box" | "Result")) => {
            let a = type_args(v);
            let p = v["path"].as_str().unwrap_or("_");
            if a.is_empty() { p.into() } else { format!("{p}<{}>", a.iter().map(spell).collect::<Vec<_>>().join(", ")) }
        }
        "resolved_path" => match w.name(c, &v["id"]) {
            Some(p) => { let a = type_args(v); if a.is_empty() { p } else { format!("{p}<{}>", a.iter().map(spell).collect::<Vec<_>>().join(", ")) } }
            None => "_".into(),
        },
        "tuple" => format!("({})", v.as_array().unwrap().iter().map(|t| spell(t) + ",").collect::<String>()),
        "slice" => format!("[{}]", spell(v)),
        "array" => format!("[{}; {}]", spell(&v["type"]), v["len"].as_str().unwrap_or("_")),
        "dyn_trait" => match dyn_fn(t) {
            Some(cb) => format!("dyn Fn({}){} + Send + Sync", cb["inputs"].as_array().unwrap().iter().map(|t| spell(t)).collect::<Vec<_>>().join(", "), if cb["output"].is_null() { String::new() } else { format!(" -> {}", spell(&cb["output"])) }),
            None => "_".into(),
        },
        _ => "_".into(),
    }
}
pub fn split_top(s: &str) -> Vec<String> {
    let (mut out, mut depth, mut cur) = (vec![], 0i32, String::new());
    for c in s.chars() {
        match c { '<' | '(' | '[' => depth += 1, '>' | ')' | ']' => depth -= 1, _ => {} }
        if c == ',' && depth == 0 { out.push(std::mem::take(&mut cur)); } else { cur.push(c); }
    }
    if !cur.trim().is_empty() { out.push(cur); }
    out
}

/// Associated types of the concrete types that rune-bind itself picks for generic parameters.
pub fn assoc(t: &Value, name: &str) -> Option<Value> {
    let (k, v) = kind(t);
    let p = v["path"].as_str().unwrap_or("");
    let a = type_args(v);
    match (k, last(p), name) {
        ("resolved_path", "IntoIter", "IntoIter") => Some(t.clone()),
        ("resolved_path", "Vec", "IntoIter") => Some(named("std::vec::IntoIter", &a)),
        ("array", _, "Item") => Some(v["type"].clone()),
        ("resolved_path", "Vec" | "IntoIter" | "Drain", "Item") => a.first().cloned(),
        ("resolved_path", "Ready", "Output") => a.first().cloned(),
        ("resolved_path", "Iter", "Item") => assoc(a.first()?, "Item"),
        ("resolved_path", "Ready", "Ok") | ("resolved_path", "Iter", "Ok") => type_args(&assoc(t, if last(p) == "Ready" { "Output" } else { "Item" })?["resolved_path"]).first().cloned(),
        ("resolved_path", "Ready", "Error") | ("resolved_path", "Iter", "Error") => type_args(&assoc(t, if last(p) == "Ready" { "Output" } else { "Item" })?["resolved_path"]).get(1).cloned(),
        ("resolved_path", "Drain", "Error") => Some(named("std::convert::Infallible", &[])),
        _ => None,
    }
}

pub fn subst(t: &Value, g: &HashMap<String, Value>) -> Value {
    if let Some(n) = t.get("generic").and_then(|v| v.as_str()) {
        if let Some(r) = g.get(n) { return r.clone(); }
    }
    if let Some(q) = t.get("qualified_path") {
        if q["self_type"]["generic"] == "Self" {
            if let Some(r) = g.get(&format!("Self::{}", q["name"].as_str().unwrap_or(""))) { return r.clone(); }
        } else {
            let inner = subst(&q["self_type"], g);
            if let Some(r) = assoc(&inner, q["name"].as_str().unwrap_or("")) { return r; }
        }
    }
    match t {
        Value::Object(o) => Value::Object(o.iter().map(|(k, v)| (k.clone(), subst(v, g))).collect()),
        Value::Array(a) => Value::Array(a.iter().map(|v| subst(v, g)).collect()),
        _ => t.clone(),
    }
}

/// Makes a substitution idempotent: values may refer to other parameters, but never to themselves.
fn close(g: HashMap<String, Value>) -> HashMap<String, Value> {
    fn seal(t: &Value, g: &HashMap<String, Value>) -> Value {
        let own = t["generic"].as_str().is_some_and(|n| g.contains_key(n))
            || (t["qualified_path"]["self_type"]["generic"] == "Self" && g.contains_key(&format!("Self::{}", t["qualified_path"]["name"].as_str().unwrap_or(""))));
        if own { return json!({"generic": "(recursive)"}); }
        match t {
            Value::Object(o) => Value::Object(o.iter().map(|(k, v)| (k.clone(), seal(v, g))).collect()),
            Value::Array(a) => Value::Array(a.iter().map(|v| seal(v, g)).collect()),
            _ => t.clone(),
        }
    }
    let twice: HashMap<_, _> = g.iter().map(|(k, v)| (k.clone(), subst(&subst(v, &g), &g))).collect();
    twice.iter().map(|(k, v)| (k.clone(), seal(v, &g))).collect()
}

fn relabel(t: &mut Value, from: &str, to: &Value) {
    match t {
        Value::Object(o) => for (k, v) in o.iter_mut() { if k == "lifetime" && v == from { *v = if to.is_null() && !from.is_empty() { Value::Null } else { to.clone() } } else { relabel(v, from, to) } },
        Value::Array(a) => a.iter_mut().for_each(|v| relabel(v, from, to)),
        _ => {}
    }
}

impl<'w> Env<'w> {
    pub fn new(w: &'w World, krate: usize, generics: HashMap<String, Value>, fn_lifetimes: BTreeSet<String>, self_expr: Option<String>) -> Self {
        Env { w, krate, generics: close(generics), fn_lifetimes, self_expr }
    }

    /// Substitutes generics and expands type aliases of the current crate.
    pub fn norm(&self, t: &Value) -> Value {
        let t = subst(t, &self.generics);
        if let Some(c) = t["resolved_path"]["path"].as_str().and_then(|p| c_type(last(p))) { return prim(c); }
        if let Some(p) = t.get("resolved_path") {
            let home = if p["id"].is_null() { None } else { self.w.resolve(self.krate, &p["id"]) };
            if let Some((d, al)) = home.and_then(|(d, i)| Some((d, self.w.item(d, &i)?["inner"].get("type_alias")?))) {
                let given = type_args(p);
                let mut g = HashMap::new();
                let ps = al["generics"]["params"].as_array().cloned().unwrap_or_default();
                for (i, gp) in ps.iter().filter(|p| p["kind"].get("type").is_some()).enumerate() {
                    let d = given.get(i).cloned().unwrap_or_else(|| gp["kind"]["type"]["default"].clone());
                    g.insert(gp["name"].as_str().unwrap_or("").to_string(), d);
                }
                let mut body = if d == self.krate { al["type"].clone() } else { self.w.export(d, &al["type"]) };
                // Lifetime parameters of an alias take the lifetimes written at the use site.
                let lts: Vec<Value> = p["args"]["angle_bracketed"]["args"].as_array().into_iter().flatten().filter_map(|a| a.get("lifetime").cloned()).collect();
                for (i, lp) in ps.iter().filter(|p| p["kind"].get("lifetime").is_some()).enumerate() {
                    relabel(&mut body, lp["name"].as_str().unwrap_or(""), lts.get(i).unwrap_or(&Value::Null));
                }
                return self.norm(&subst(&body, &g));
            }
        }
        t
    }

    pub fn lifetimes(&self, t: &Value, out: &mut Life) {
        match t {
            Value::Object(o) => {
                if let Some(r) = o.get("borrowed_ref") {
                    match r["lifetime"].as_str() { None | Some("'_") => out.elided = true, Some(l) => { out.named.insert(l.into()); } }
                }
                if let Some(p) = o.get("resolved_path") {
                    let ls: Vec<_> = p["args"]["angle_bracketed"]["args"].as_array().into_iter().flatten().filter_map(|a| a["lifetime"].as_str()).collect();
                    for l in &ls { if *l == "'_" { out.elided = true } else { out.named.insert(l.to_string()); } }
                    if ls.is_empty() && self.w.may_borrow(self.krate, &p["id"]) { out.elided = true; }
                }
                if o.contains_key("impl_trait") || o.contains_key("dyn_trait") { out.elided = true; }
                for v in o.values() { self.lifetimes(v, out); }
            }
            Value::Array(a) => a.iter().for_each(|v| self.lifetimes(v, out)),
            _ => {}
        }
        out.named.remove("'static");
    }

    fn text_arg(&self, a: &mut Args, what: &str, lt: Option<&str>, life: &Life) -> String {
        let (p, n) = (a.word(&format!("{what}: ptr")), a.word(&format!("{what}: len")));
        match self.storage(lt, life) {
            Store::Hold => { a.setup.push(format!("let b_{p} = src.hold(g, {p}, {n});")); format!("b_{p}") }
            Store::Leak => format!("&*Box::leak(raw::<u8>(g, {p}, {n}).to_vec().into_boxed_slice())"),
            Store::Call => format!("raw::<u8>(g, {p}, {n})"),
        }
    }
    fn storage(&self, lt: Option<&str>, life: &Life) -> Store {
        match lt {
            None | Some("'_") => if life.elided { Store::Hold } else { Store::Call },
            Some(l) if life.named.contains(l) => Store::Hold,
            Some(l) if self.fn_lifetimes.contains(l) => Store::Call,
            _ => Store::Leak,
        }
    }

    pub fn param(&self, t: &Value, name: &str, a: &mut Args, life: &Life) -> R<String> {
        let t = self.norm(t);
        let (k, v) = kind(&t);
        let any = life.elided || !life.named.is_empty();
        Ok(match k {
            "primitive" => {
                let p = v.as_str().unwrap();
                match p {
                    "u128" | "i128" => { let (l, h) = (a.word(&format!("{name}: {p} low")), a.word(&format!("{name}: {p} high"))); format!("(({l} as u128 | ({h} as u128) << 64) as {p})") }
                    "str" | "never" => return Err(format!("unsized argument {p}")),
                    _ => { let w = a.word(&format!("{name}: {p}")); num_in(p, &w)? }
                }
            }
            "tuple" => {
                let mut es = String::new();
                for (i, e) in v.as_array().unwrap().iter().enumerate() { es += &format!("{}, ", self.param(e, &format!("{name}.{i}"), a, life)?); }
                format!("({es})")
            }
            "array" => match v["type"]["primitive"].as_str() {
                Some("u8") => format!("array({})", self.text_arg(a, name, None, &Life::default())),
                _ => { let w = a.word(&format!("{name}: list of {} {}", v["len"].as_str().unwrap_or("?"), show(&v["type"]))); format!("take_list({w}).into_iter().map(|e| {}).collect::<Vec<_>>().try_into().unwrap_or_else(|_| fatal(\"wrong array length\"))", self.elem_in(&v["type"], "e")?) }
            },
            "raw_pointer" => {
                let m = v["is_mutable"] == true;
                let w = a.word(&format!("{name}: *{} {}", if m { "mut" } else { "const" }, show(&v["type"])));
                format!("{w} as usize as *{} _", if m { "mut" } else { "const" })
            }
            "function_pointer" if v["header"]["abi"].to_string().contains("C") || v["header"]["abi"].to_string().contains("System") => {
                let w = a.word(&format!("{name}: C function pointer"));
                format!("std::mem::transmute({w} as usize)")
            }
            "borrowed_ref" if v["is_mutable"] == true && last(v["type"]["resolved_path"]["path"].as_str().unwrap_or("")) == "Context" =>
                "&mut std::task::Context::from_waker(std::task::Waker::noop())".into(),
            "borrowed_ref" if v["type"].get("dyn_trait").is_some() => {
                let m = v["is_mutable"] == true;
                match dyn_fn(&v["type"]) {
                    Some(cb) => format!("&{}{}", if m { "mut " } else { "" }, self.param(&json!({ "callback": cb }), name, a, life)?),
                    None => {
                        // Any stand-in that implements the trait can be coerced to the object.
                        let tr = last(v["type"]["dyn_trait"]["traits"][0]["trait"]["path"].as_str().unwrap_or("")).to_string();
                        let (ty, e) = match tr.as_str() {
                            "Write" | "Read" | "BufRead" | "Seek" | "Buffer" if m => {
                                let t = if tr == "Buffer" || tr == "Write" { named("Vec", &[prim("u8")]) } else { named("Cursor", &[named("Vec", &[prim("u8")])]) };
                                (show(&t), if tr == "Buffer" || tr == "Write" { "get_mut::<Vec<u8>>".to_string() } else { "get_mut::<std::io::Cursor<Vec<u8>>>".to_string() })
                            }
                            "Debug" | "Display" | "ToString" | "Any" | "ToSql" | "Error" if !m => ("bytes as String".to_string(), String::new()),
                            _ => return Err(format!("argument type {}", show(&t))),
                        };
                        if e.is_empty() { format!("&{}", self.param(&named("String", &[]), name, a, &Life::default())?) }
                        else { let w = a.word(&format!("{name}: &mut {ty}")); a.handles.push((w.clone(), true)); format!("{e}(g, {w})") }
                    }
                }
            }
            "borrowed_ref" if !v["is_mutable"].as_bool().unwrap_or(false) && v["type"].get("borrowed_ref").is_some() => format!("&({})", self.param(&v["type"], name, a, life)?),
            "borrowed_ref" => {
                let lt = v["lifetime"].as_str();
                let m = v["is_mutable"] == true;
                let inner = self.norm(&v["type"]);
                let (ik, iv) = kind(&inner);
                let iname = iv["path"].as_str().map(last).unwrap_or("");
                match ik {
                    "primitive" if iv == "str" && !m => format!("text({})", self.text_arg(a, name, lt, life)),
                    "primitive" if m => { let w = a.word(&format!("{name}: ptr to {}", iv.as_str().unwrap())); format!("&mut raw_mut::<{}>(g, {w}, 1)[0]", iv.as_str().unwrap()) }
                    "slice" if iv["primitive"] == "u8" && !m => self.text_arg(a, name, lt, life),
                    "slice" if iv["primitive"].as_str().is_some_and(is_num) => {
                        if !matches!(self.storage(lt, life), Store::Call) { return Err("numeric slice is kept by the result".into()); }
                        let p = iv["primitive"].as_str().unwrap();
                        let (x, n) = (a.word(&format!("{name}: ptr to {p}")), a.word(&format!("{name}: count")));
                        format!("raw{}::<{p}>(g, {x}, {n})", if m { "_mut" } else { "" })
                    }
                    "array" if !m && iv["type"]["primitive"] == "u8" => format!("&{}", self.param(&inner, name, a, life)?),
                    "slice" if !m => {
                        if !matches!(self.storage(lt, life), Store::Call) { return Err("slice of values is kept by the result".into()); }
                        format!("&{}[..]", self.param(&named("Vec", &[iv.clone()]), name, a, life)?)
                    }
                    "resolved_path" if !m && matches!(iname, "Path" | "OsStr") => format!("text({}).as_ref()", self.text_arg(a, name, lt, life)),
                    "primitive" | "tuple" => format!("&({})", self.param(&inner, name, a, life)?),
                    "resolved_path" if (is_text(iname) || iname == "Vec") && !any => format!("&{}{}", if m { "mut " } else { "" }, self.param(&inner, name, a, life)?),
                    "resolved_path" if !m && is_byte_array(iv) => format!("{}.into()", self.text_arg(a, name, lt, life)),
                    "resolved_path" => {
                        let w = a.word(&format!("{name}: {} {}", if m { "&mut" } else { "&" }, show(&inner)));
                        match self.storage(lt, life) {
                            Store::Hold => a.setup.push(format!("src.tie({w}, {m});")),
                            Store::Leak => return Err("stores a borrowed handle inside the receiver".into()),
                            Store::Call => if any { a.setup.push(format!("src.inherit({w});")) },
                        }
                        a.handles.push((w.clone(), m));
                        let ty = self.self_expr.as_ref().filter(|_| name == "self").map(|e| format!("::<{e}>")).unwrap_or_default();
                        if self.w.is_unsized(self.krate, &iv["id"]) {
                            let e = self.self_expr.as_ref().filter(|_| name == "self").cloned().unwrap_or_else(|| "_".into());
                            if m { format!("&mut **get_mut::<&mut {e}>(g, {w})") } else { format!("&**get::<&{e}>(g, {w})") }
                        } else { format!("get{}{ty}(g, {w})", if m { "_mut" } else { "" }) }
                    }
                    _ => return Err(format!("argument type {}", show(&t))),
                }
            }
            "resolved_path" => {
                let n = last(v["path"].as_str().unwrap_or(""));
                let ta = type_args(v);
                match n {
                    _ if is_text(n) => format!("{}::from(text({}))", owned_text(n), self.text_arg(a, name, None, &Life::default())),
                    "Cow" => match kind(&ta[0]).0 {
                        "primitive" => format!("text({}).to_string().into()", self.text_arg(a, name, None, &Life::default())),
                        "slice" => format!("{}.to_vec().into()", self.text_arg(a, name, None, &Life::default())),
                        _ => return Err(format!("argument type {}", show(&t))),
                    },
                    "Vec" if ta[0]["primitive"] == "u8" => format!("{}.to_vec()", self.text_arg(a, name, None, &Life::default())),
                    "Vec" => {
                        let w = a.word(&format!("{name}: list of {}", show(&ta[0])));
                        format!("take_list({w}).into_iter().map(|e| {}).collect::<Vec<_>>()", self.elem_in(&ta[0], "e")?)
                    }
                    _ if is_byte_array(v) => format!("<&_>::from({}).clone()", self.text_arg(a, name, None, &Life::default())),
                    "Range" | "RangeInclusive" if ta.first().is_some_and(|t| t["primitive"].is_string()) => {
                        let (s, e) = (self.param(&ta[0], &format!("{name} start"), a, life)?, self.param(&ta[0], &format!("{name} end"), a, life)?);
                        format!("({s})..{}({e})", if n == "Range" { "" } else { "=" })
                    }
                    "Cursor" => format!("std::io::Cursor::new({}.to_vec())", self.text_arg(a, name, None, &Life::default())),
                    "Duration" => { let w = a.word(&format!("{name}: nanoseconds")); format!("std::time::Duration::from_nanos({w})") }
                    "Pin" if ta[0].get("borrowed_ref").is_some() => format!("std::pin::Pin::new({})", self.param(&ta[0], name, a, life)?),
                    "Box" if dyn_fn(&ta[0]).is_some() => format!("Box::new({})", self.param(&json!({"callback": dyn_fn(&ta[0])}), name, a, life)?),
                    "Ready" if last(v["path"].as_str().unwrap_or("")) == "Ready" && v["id"].is_null() => {
                        let inner = &ta[0];
                        if let Some(r) = inner["resolved_path"]["path"].as_str().filter(|p| last(p) == "Result") { let _ = r; format!("std::future::ready(Ok({}))", self.param(&type_args(&inner["resolved_path"])[0], name, a, life)?) }
                        else { format!("std::future::ready({})", self.param(inner, name, a, life)?) }
                    }
                    "IntoIter" if v["id"].is_null() && !ta.is_empty() => format!("{}.into_iter()", self.param(&named("Vec", &ta), name, a, life)?),
                    "Box" if kind(&ta[0]).0 != "dyn_trait" => format!("Box::new({})", self.param(&ta[0], name, a, life)?),
                    "Option" => {
                        let inner = self.norm(&ta[0]);
                        let direct = matches!(kind(&inner).0, "resolved_path" | "borrowed_ref") && !show(&inner).contains("Duration");
                        let flag = if direct { format!("a{}", a.words.len()) } else { a.word(&format!("{name}: 1=Some 0=None")) };
                        let before = a.setup.len();
                        let e = self.param(&inner, name, a, life)?;
                        for s in &mut a.setup[before..] { if !s.starts_with("let") { *s = format!("if {flag} != 0 {{ {s} }}"); } }
                        if direct { let i: usize = flag[1..].parse().unwrap(); a.words[i] += " (0=None)"; }
                        format!("if {flag} != 0 {{ Some({e}) }} else {{ None }}")
                    }
                    _ => {
                        let w = a.word(&format!("{name}: {} (moved)", show(&t)));
                        if any { a.setup.push(format!("src.inherit({w});")); }
                        a.handles.push((w.clone(), true));
                        let ty = self.self_expr.as_ref().filter(|_| name == "self").map(|e| format!("::<{e}>")).unwrap_or_default();
                        format!("take{ty}({w})")
                    }
                }
            }
            "callback" => {
                let w = a.word(&format!("{name}: cb"));
                let ins = v["inputs"].as_array().unwrap();
                let mut vars = vec![];
                let mut conv = String::new();
                let mut done = String::new();
                for (i, ty) in ins.iter().enumerate() {
                    let t = self.norm(ty);
                    // Reference arguments need a written type for the closure to be higher-ranked.
                    vars.push(if kind(&t).0 == "borrowed_ref" { format!("c{i}: {}", spell(self.w, self.krate, &t)) } else { format!("c{i}") });
                    conv += &format!("let h{i} = {}; ", self.ret(ty, &format!("c{i}"))?);
                    if t.get("primitive").is_none() { done += &format!("release(h{i}); "); }
                }
                let out = if v["output"].is_null() { "()".to_string() } else { self.elem_in(&v["output"], "r")? };
                let hs = (0..ins.len()).map(|i| format!("h{i}")).collect::<Vec<_>>().join(", ");
                format!("move |{}| {{ let src = Src::default(); let f: extern \"system\" fn({}) -> u64 = std::mem::transmute({w} as usize); {conv}let r = f({hs}); let o = {out}; {done}o }}",
                    vars.join(", "), vec!["u64"; ins.len()].join(", "))
            }
            "generic" => return Err(format!("generic type {} needs a [rust-inst] entry or glue crate", v.as_str().unwrap_or("?"))),
            _ => return Err(format!("argument type {}", show(&t))),
        })
    }

    /// Converts a single word (list element or callback result) into a Rust value.
    fn elem_in(&self, t: &Value, w: &str) -> R<String> {
        let t = self.norm(t);
        let (k, v) = kind(&t);
        Ok(match k {
            "primitive" => num_in(v.as_str().unwrap(), w)?,
            "tuple" if v.as_array().unwrap().is_empty() => format!("{{ let _ = {w}; }}"),
            "tuple" => {
                let mut es = String::new();
                for (i, x) in v.as_array().unwrap().iter().enumerate() { es += &format!("{}, ", self.elem_in(x, &format!("l[{i}]"))?); }
                format!("{{ let l = take_list({w}); if l.len() != {} {{ fatal(\"wrong tuple length\") }} ({es}) }}", v.as_array().unwrap().len())
            }
            "borrowed_ref" if v["type"]["primitive"] == "str" => format!("text(get::<Vec<u8>>(g, {w}))"),
            "borrowed_ref" if v["type"]["slice"]["primitive"] == "u8" => format!("&get::<Vec<u8>>(g, {w})[..]"),
            "borrowed_ref" if v["is_mutable"] != true && kind(&v["type"]).0 == "resolved_path" => format!("get(g, {w})"),
            "resolved_path" => match last(v["path"].as_str().unwrap_or("")) {
                n if is_text(n) => format!("{}::from(text(&take::<Vec<u8>>({w})))", owned_text(n)),
                _ => format!("take({w})"),
            },
            _ => return Err(format!("element type {}", show(&t))),
        })
    }

    pub fn ret(&self, t: &Value, e: &str) -> R<String> {
        let t = self.norm(t);
        let (k, v) = kind(&t);
        let own = format!("own({e}, &src)");
        Ok(match k {
            "" => format!("{{ {e}; 0 }}"),
            "tuple" => {
                let es = v.as_array().unwrap();
                if es.is_empty() { return Ok(format!("{{ {e}; 0 }}")); }
                let vs: Vec<_> = (0..es.len()).map(|i| format!("t{i}")).collect();
                let mut cs = vec![];
                for (x, ty) in vs.iter().zip(es) { cs.push(self.ret(ty, x)?); }
                format!("{{ let ({},) = {e}; list(vec![{}], &src) }}", vs.join(", "), cs.join(", "))
            }
            "primitive" => match v.as_str().unwrap() {
                "never" => format!("{{ {e} }}"),
                "f32" | "f64" => format!("({e}).to_bits() as u64"),
                "u128" | "i128" => format!("bytes(({e}).to_string())"),
                "str" => return Err("unsized result".into()),
                _ => format!("({e}) as u64"),
            },
            "array" | "slice" if v["type"]["primitive"] == "u8" => format!("bytes(({e}).to_vec())"),
            "array" => format!("list(({e}).into_iter().map(|x| {}).collect(), &src)", self.ret(&v["type"], "x")?),
            "borrowed_ref" => {
                let inner = self.norm(&v["type"]);
                let m = v["is_mutable"] == true;
                let (ik, iv) = kind(&inner);
                let n = iv["path"].as_str().map(last).unwrap_or("");
                let by_ref = |x: &Value| json!({"borrowed_ref": {"lifetime": v["lifetime"], "is_mutable": false, "type": x}});
                match ik {
                    "primitive" if iv == "str" => format!("bytes(({e}).as_bytes())"),
                    "primitive" if !m => self.ret(&inner, &format!("*({e})"))?,
                    "slice" if iv["primitive"] == "u8" => format!("bytes(({e}).to_vec())"),
                    "array" if iv["type"]["primitive"] == "u8" => format!("bytes(({e}).to_vec())"),
                    "slice" => format!("list(({e}).iter().map(|x| {}).collect(), &src)", self.ret(&by_ref(iv), "x")?),
                    "resolved_path" if !m && matches!(n, "Path" | "OsStr" | "PathBuf" | "OsString") => format!("bytes(({e}).to_string_lossy().into_owned())"),
                    "resolved_path" if !m && n == "String" => format!("bytes(({e}).as_bytes())"),
                    "resolved_path" if !m && n == "Vec" => self.ret(&by_ref(&json!({"slice": type_args(iv)[0]})), &format!("({e})[..]"))?.replacen("(((", "((&(", 1),
                    "resolved_path" if !m && n == "Option" => self.ret(&named("Option", &[by_ref(&type_args(iv)[0])]), &format!("({e}).as_ref()"))?,
                    "resolved_path" if self.w.is_unsized(self.krate, &iv["id"]) => own,
                    "resolved_path" => format!("lend{}({e}, &src)", if m { "_mut" } else { "" }),
                    _ => own,
                }
            }
            "resolved_path" => {
                let ta = type_args(v);
                match last(v["path"].as_str().unwrap_or("")) {
                    _ if is_byte_array(v) => format!("bytes(({e}).to_vec())"),
                    "String" => format!("bytes({e})"),
                    "PathBuf" | "OsString" => format!("bytes(({e}).to_string_lossy().into_owned())"),
                    "Cow" if matches!(kind(&ta[0]).0, "primitive" | "slice") => format!("bytes(({e}).into_owned())"),
                    "Duration" => format!("({e}).as_nanos() as u64"),
                    "Poll" if !ta.is_empty() => format!("match {e} {{ std::task::Poll::Ready(v) => {}, std::task::Poll::Pending => pending() }}", self.ret(&ta[0], "v")?),
                    "Pin" if ta[0].get("borrowed_ref").is_some() => own,
                    "Ordering" => format!("({e}) as i8 as i64 as u64"),
                    "Vec" if ta.first().is_some_and(|x| x["primitive"] == "u8") => format!("bytes({e})"),
                    "Vec" if !ta.is_empty() => format!("list(({e}).into_iter().map(|x| {}).collect(), &src)", self.ret(&ta[0], "x")?),
                    "Option" if !ta.is_empty() => format!("match {e} {{ Some(v) => {}, None => none() }}", self.ret(&ta[0], "v")?),
                    "Result" => {
                        let ok = ta.first().cloned().unwrap_or(json!({ "tuple": [] }));
                        format!("match {e} {{ Ok(v) => {}, Err(x) => fail((&&&Msg(&x)).msg()) }}", self.ret(&ok, "v")?)
                    }
                    _ => own,
                }
            }
            "impl_trait" => {
                let assoc = |tr: &str, name: &str| v.as_array().into_iter().flatten().find_map(|b| {
                    let t = &b["trait_bound"]["trait"];
                    if last(t["path"].as_str()?) != tr { return None; }
                    t["args"]["angle_bracketed"]["constraints"].as_array()?.iter().find(|c| c["name"] == name)
                        .map(|c| c["binding"]["equality"]["type"].clone())
                });
                if let Some(i) = assoc("Iterator", "Item") {
                    format!("{{ let mut it = {e}; let s2 = src.clone(); iter(move || {{ let src = s2.clone(); it.next().map(|x| {}) }}, &src) }}", self.ret(&i, "x")?)
                } else if let Some(o) = assoc("Future", "Output") {
                    self.ret(&o, &format!("run({e})"))?
                } else { own }
            }
            "raw_pointer" => format!("({e}) as *const () as usize as u64"),
            _ => own,
        })
    }
}

enum Store { Hold, Leak, Call }

fn num_in(p: &str, w: &str) -> R<String> {
    Ok(match p {
        "u64" | "usize" => format!("{w} as {p}"),
        "u8" | "u16" | "u32" => format!("int::<{p}>({w})"),
        "i8" | "i16" | "i32" | "i64" | "isize" => format!("{w} as i64 as {p}"),
        "bool" => format!("{w} != 0"),
        "f64" => format!("f64::from_bits({w})"),
        "f32" => format!("f32::from_bits({w} as u32)"),
        "char" => format!("chr({w})"),
        _ => return Err(format!("argument type {p}")),
    })
}
