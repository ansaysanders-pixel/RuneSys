//! Loads rustdoc JSON for the dependency graph on demand.
use serde_json::Value;
use std::cell::{OnceCell, RefCell};
use std::collections::HashMap;
use std::path::PathBuf;
use std::process::Command;

pub struct World {
    pub dir: PathBuf,
    meta: Value,
    slots: Vec<(String, String, String, OnceCell<Option<Value>>)>,
    pub names: RefCell<HashMap<(usize, String), String>>,
    by_path: RefCell<HashMap<usize, HashMap<String, String>>>,
}

pub fn key(id: &Value) -> String { id.as_str().map(String::from).unwrap_or_else(|| id.to_string()) }

impl World {
    pub fn new(dir: PathBuf, offline: bool) -> Result<World, String> {
        let mut c = Command::new("cargo");
        c.args(["metadata", "--format-version", "1", "--manifest-path"]).arg(dir.join("Cargo.toml"));
        if offline { c.arg("--offline"); }
        let o = c.output().map_err(|e| format!("cannot run cargo: {e}"))?;
        if !o.status.success() { return Err(String::from_utf8_lossy(&o.stderr).into()); }
        let meta: Value = serde_json::from_slice(&o.stdout).map_err(|e| e.to_string())?;
        let slots = meta["packages"].as_array().unwrap().iter().filter_map(|p| {
            let t = p["targets"].as_array()?.iter().find(|t| t["kind"].as_array().unwrap().iter().any(|k| {
                matches!(k.as_str().unwrap(), "lib" | "rlib" | "cdylib" | "staticlib" | "dylib") }))?;
            Some((t["name"].as_str()?.replace('-', "_"), format!("{}@{}", p["name"].as_str()?, p["version"].as_str()?), p["id"].as_str()?.to_string(), OnceCell::new()))
        }).collect();
        Ok(World { dir, meta, slots, names: Default::default(), by_path: Default::default() })
    }
    /// Direct dependencies as (name used in Rust source, crate slot).
    pub fn direct(&self) -> Vec<(String, usize)> {
        let root = &self.meta["resolve"]["root"];
        let node = self.meta["resolve"]["nodes"].as_array().unwrap().iter().find(|n| &n["id"] == root).unwrap();
        node["deps"].as_array().unwrap().iter().filter_map(|d| {
            let i = self.slots.iter().position(|s| Some(s.2.as_str()) == d["pkg"].as_str())?;
            Some((d["name"].as_str()?.to_string(), i))
        }).collect()
    }
    pub fn spec(&self, c: usize) -> &str { &self.slots[c].1 }
    pub fn slot(&self, lib: &str) -> Option<usize> { self.slots.iter().position(|s| s.0 == lib) }

    pub fn lib(&self, c: usize) -> &str { &self.slots[c].0 }
    pub fn doc(&self, c: usize) -> Option<&Value> {
        self.slots[c].3.get_or_init(|| {
            eprintln!("  documenting {}", self.slots[c].1);
            let target = self.dir.join("target");
            let o = Command::new("cargo").env("RUSTC_BOOTSTRAP", "1").current_dir(&self.dir)
                .args(["rustdoc", "--lib", "-p", &self.slots[c].1, "--target-dir"]).arg(&target)
                .args(["--", "-Z", "unstable-options", "--output-format", "json", "--cap-lints", "allow", "--document-private-items"]).output().ok()?;
            if !o.status.success() {
                eprintln!("  rustdoc failed for {}:\n{}", self.slots[c].1, String::from_utf8_lossy(&o.stderr));
                return None;
            }
            let f = target.join("doc").join(format!("{}.json", self.slots[c].0));
            // typenum nests types deeper than serde_json allows by default.
            let b = std::fs::read(f).ok()?;
            let mut de = serde_json::Deserializer::from_slice(&b);
            de.disable_recursion_limit();
            serde::Deserialize::deserialize(&mut de).map_err(|e| eprintln!("  cannot read rustdoc output for {}: {e}", self.slots[c].1)).ok()
        }).as_ref()
    }
    /// Every document read so far, except type-level numbers, whose impls recurse without end.
    pub fn loaded(&self) -> impl Iterator<Item = (usize, &Value)> { self.slots.iter().enumerate().filter(|(_, s)| s.0 != "typenum").filter_map(|(i, s)| Some((i, s.3.get()?.as_ref()?))) }
    pub fn item(&self, c: usize, id: &Value) -> Option<&Value> {
        if id.is_null() { return None; }
        self.doc(c)?["index"].get(key(id))
    }
    /// Follows an id to the crate that defines it.
    pub fn resolve(&self, c: usize, id: &Value) -> Option<(usize, Value)> {
        if self.item(c, id).is_some() { return Some((c, id.clone())); }
        let p = self.doc(c)?["paths"].get(key(id))?;
        let path = p["path"].as_array()?.iter().map(|s| s.as_str().unwrap()).collect::<Vec<_>>().join("::");
        let lib = self.doc(c)?["external_crates"][p["crate_id"].to_string()]["name"].as_str()?.to_string();
        if matches!(lib.as_str(), "std" | "core" | "alloc") { return None; }
        let d = self.slot(&lib)?;
        let doc = self.doc(d)?;
        let mut m = self.by_path.borrow_mut();
        let t = m.entry(d).or_insert_with(|| doc["paths"].as_object().into_iter().flatten().filter(|(_, p)| p["crate_id"] == 0)
            .map(|(k, p)| (p["path"].as_array().unwrap().iter().map(|s| s.as_str().unwrap()).collect::<Vec<_>>().join("::"), k.clone())).collect());
        let k = t.get(&path)?;
        Some((d, serde_json::from_str(k).unwrap_or(Value::String(k.clone()))))
    }
    /// A spelling of the item that generated code can use.
    pub fn name(&self, c: usize, id: &Value) -> Option<String> {
        if let Some((d, i)) = self.resolve(c, id) { 
            if let Some(n) = self.names.borrow().get(&(d, key(&i))) { return Some(n.clone()); }
            // typenum is only reachable through generic-array, which re-exports the whole crate.
            if self.slots[d].0 != "typenum" { return None; }
            let home = self.names.borrow().values().filter_map(|n| n.strip_suffix("generic_array::GenericArray").map(String::from)).min()?;
            return Some(format!("{home}generic_array::typenum::{}", self.item(d, &i)?["name"].as_str()?));
        }
        let doc = self.doc(c)?;
        let p = &doc["paths"].get(key(id))?;
        let lib = doc["external_crates"][p["crate_id"].to_string()]["name"].as_str()?;
        if !matches!(lib, "std" | "core" | "alloc") { return None; }
        let mut v: Vec<&str> = p["path"].as_array()?.iter().filter_map(|s| s.as_str()).collect();
        v[0] = "std";
        // rustdoc reports defining modules, some of which std keeps private.
        const PRIVATE: &[&str] = &["range", "random", "into_iter", "adapters", "sources", "non_null", "unique", "ip_addr", "socket_addr", "tcp", "udp", "nonzero", "function", "arith", "bit", "deref"];
        let n = v.len();
        if n > 2 && lib != "std" || n > 3 { let last = v[n - 1]; v.retain(|m| !PRIVATE.contains(m) || *m == last); }
        if v[n.min(v.len()) - 1] == "RandomState" { return Some("std::collections::hash_map::RandomState".into()); }
        if v.last() == Some(&"Error") && v.starts_with(&["std", "io"]) { return Some("std::io::Error".into()); }
        Some(v.join("::"))
    }
    /// Rewrites ids into public paths so that a type can leave the crate whose JSON defines it.
    pub fn export(&self, c: usize, t: &Value) -> Value {
        match t {
            Value::Object(o) => {
                let mut m: serde_json::Map<String, Value> = o.iter().map(|(k, v)| (k.clone(), if k == "id" { Value::Null } else { self.export(c, v) })).collect();
                if let (Some(id), Some(_)) = (o.get("id").filter(|i| !i.is_null()), o.get("path")) {
                    if let Some(n) = self.name(c, id) { m.insert("path".into(), Value::String(n)); }
                }
                Value::Object(m)
            }
            Value::Array(a) => Value::Array(a.iter().map(|v| self.export(c, v)).collect()),
            _ => t.clone(),
        }
    }
    /// Structs that end in a slice, string or trait object can only be handled by reference.
    pub fn is_unsized(&self, c: usize, id: &Value) -> bool {
        let Some((c, id)) = (if id.is_null() { None } else { self.resolve(c, id) }) else { return false };
        let Some(k) = self.item(c, &id).and_then(|i| i["inner"]["struct"].get("kind")) else { return false };
        let f = k["plain"]["fields"].as_array().or(k["tuple"].as_array()).and_then(|f| f.last()).and_then(|f| self.item(c, f));
        f.is_some_and(|f| { let t = &f["inner"]["struct_field"]; t.get("slice").is_some() || t["primitive"] == "str" || t.get("dyn_trait").is_some() })
    }
    /// The `Output` type when an item implements `Future`.
    pub fn future_output(&self, c: usize, id: &Value) -> Option<Value> {
        let it = self.item(c, id)?;
        let (_, v) = crate::types::kind(&it["inner"]);
        v["impls"].as_array()?.iter().filter_map(|i| self.item(c, i)).find_map(|i| {
            let im = &i["inner"]["impl"];
            if im["trait"]["path"].as_str().map(crate::types::last) != Some("Future") || !im["blanket_impl"].is_null() { return None; }
            im["items"].as_array()?.iter().filter_map(|x| self.item(c, x)).find_map(|x| x["inner"].get("assoc_type").map(|t| t["type"].clone()))
        })
    }
    /// True when a path without written lifetimes could still hide one.
    pub fn may_borrow(&self, c: usize, id: &Value) -> bool {
        if id.is_null() { return false; }
        if let Some(i) = self.item(c, id) {
            let (_, v) = crate::types::kind(&i["inner"]);
            return v["generics"]["params"].as_array().into_iter().flatten().any(|p| p["kind"].get("lifetime").is_some());
        }
        if let Some((d, i)) = self.resolve(c, id) { return self.may_borrow(d, &i); }
        let Some(doc) = self.doc(c) else { return true };
        let lib = doc["external_crates"][doc["paths"][key(id)]["crate_id"].to_string()]["name"].as_str().unwrap_or("");
        !matches!(lib, "std" | "core" | "alloc")
    }
}
