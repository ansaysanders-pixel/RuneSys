//! rune-bind: call arbitrary Rust crates from RuneSys source.
mod api;
mod glue;
mod types;
mod world;

use api::Gen;
use serde_json::{json, Value};
use std::collections::{BTreeMap, HashMap};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{exit, Command};

const RUNTIME: &str = include_str!("runtime.rs");
const BUILTINS: &str = include_str!("builtins.rs");
const VERSION: u32 = 15;

const USAGE: &str = "usage:
  rune-bind index  <Rune.toml> [--offline]          bind every crate in [rust-crates]
  rune-bind search <Rune.toml> <text>               find callable APIs and their arguments
  rune-bind expand <Rune.toml> [--offline]          rewrite rust[path](..) calls, emit build inputs
  rune-bind check  <Rune.toml> <file.rn>            validate a buffer against the index (editors)
  rune-bind build  <Rune.toml> [-o app.exe] [--entry main.rn] [--opt] [--offline]
  rune-bind glue   <Rune.toml> <path|glue::name> [--want \"text\"] [--ai \"command\"]
                                                    scaffold (and let an AI command write) Rust glue
  rune-bind glue-check <Rune.toml>                  compile the glue crate and refresh its bindings
  rune-bind report <Rune.toml>                      coverage per crate, with reasons";

type Res<T> = Result<T, String>;

fn main() {
    let a: Vec<String> = std::env::args().skip(1).collect();
    if a.len() < 2 { eprintln!("{USAGE}"); exit(2) }
    // Deeply nested generic types overflow the 1 MB main thread stack on Windows.
    let r = std::thread::Builder::new().stack_size(256 << 20).spawn(move || run(&a)).unwrap().join().unwrap_or_else(|_| exit(101));
    if let Err(e) = r { eprintln!("rune-bind: {e}"); exit(1) }
}

struct Project { dir: PathBuf, name: String, entry: PathBuf, caps: String, opt: bool, crates: toml::Table, inst: HashMap<String, Vec<String>>, work: PathBuf }

fn load(manifest: &str) -> Res<Project> {
    let m = fs::canonicalize(manifest).map_err(|e| format!("{manifest}: {e}"))?;
    let m = PathBuf::from(m.to_string_lossy().trim_start_matches(r"\\?\"));
    let t: toml::Table = fs::read_to_string(&m).map_err(|e| e.to_string())?.parse().map_err(|e| format!("{manifest}: {e}"))?;
    let dir = m.parent().unwrap().to_path_buf();
    let p = t.get("package").and_then(|p| p.as_table()).ok_or("missing [package]")?;
    let s = |k: &str, d: &str| p.get(k).and_then(|v| v.as_str()).unwrap_or(d).to_string();
    let mut crates = t.get("rust-crates").and_then(|c| c.as_table()).cloned().ok_or("missing [rust-crates]")?;
    for (_, v) in crates.iter_mut() {
        if let Some(q) = v.get("path").and_then(|p| p.as_str()).map(|q| dir.join(q)) {
            v.as_table_mut().unwrap().insert("path".into(), q.to_string_lossy().replace('\\', "/").into());
        }
    }
    let mut inst = HashMap::new();
    if let Some(i) = t.get("rust-inst").and_then(|c| c.as_table()) {
        for (k, v) in i {
            let l = match v { toml::Value::Array(a) => a.iter().filter_map(|x| x.as_str().map(String::from)).collect(), v => vec![v.as_str().unwrap_or("").to_string()] };
            inst.insert(k.clone(), l);
        }
    }
    let name = s("name", "app");
    let work = dir.join("target").join("rune-bind");
    Ok(Project { entry: dir.join(s("entry", "main.rn")), caps: s("capabilities", "ffi"), opt: p.get("opt").and_then(|v| v.as_bool()).unwrap_or(false), dir, name, crates, inst, work })
}

fn run(a: &[String]) -> Res<()> {
    let mut p = load(&a[1])?;
    if let Some(e) = a.iter().position(|x| x == "--entry").and_then(|i| a.get(i + 1)) { p.entry = PathBuf::from(e); }
    let has = |f: &str| a.iter().any(|x| x == f);
    match a[0].as_str() {
        "index" => { let i = index(&p, has("--offline"), true)?; report(&i, false); println!("{}", p.work.join("api.json").display()); Ok(()) }
        "report" => { report(&index(&p, has("--offline"), false)?, true); Ok(()) }
        "search" => {
            let q = a.get(2).ok_or(USAGE)?.to_lowercase();
            for f in index(&p, has("--offline"), false)?["api"].as_array().unwrap() {
                let path = f["path"].as_str().unwrap();
                if !path.to_lowercase().contains(&q) { continue; }
                if f["name"].is_null() { println!("-  {path}\n     unavailable: {}", f["reason"].as_str().unwrap()); continue; }
                println!("rust[{path}]({})\n     {}  {}", words(f).join(", "), f["sig"].as_str().unwrap(), f["note"].as_str().unwrap());
            }
            Ok(())
        }
        "expand" => expand(&p, has("--offline")).map(|d| println!("{}", d.display())),
        "glue" => {
            let opt = |f: &str| a.iter().position(|x| x == f).and_then(|i| a.get(i + 1)).cloned();
            // Only the caller's own environment or flag may name a command to run, never the project file.
            let ai = opt("--ai").or_else(|| std::env::var("RUNE_GLUE_AI").ok()).filter(|c| !c.trim().is_empty());
            let path = a.get(2).ok_or(USAGE)?.clone();
            glue::run(&mut p, &a[1], &path, opt("--want").as_deref(), ai.as_deref(), has("--offline"))
        }
        "glue-check" => glue::check(&p, &glue::library(&p)?, has("--offline")),
        "check" => check(&p, a.get(2).ok_or(USAGE)?),
        "build" => build(&p, a, has("--offline"), has("--opt") || p.opt),
        _ => Err(USAGE.into()),
    }
}
fn words(f: &Value) -> Vec<&str> { f["args"].as_array().unwrap().iter().map(|w| w.as_str().unwrap()).collect() }

fn fnv(s: &str) -> String {
    format!("{:016x}", s.bytes().fold(0xcbf29ce484222325u64, |h, b| (h ^ b as u64).wrapping_mul(0x100000001b3)))
}
/// Contents of local path dependencies, so that edited glue crates are re-indexed.
fn local_sources(t: &toml::Table) -> String {
    fn walk(d: &Path, out: &mut String) {
        let mut es: Vec<_> = fs::read_dir(d).into_iter().flatten().flatten().map(|e| e.path()).collect();
        es.sort();
        for e in es {
            if e.is_dir() { if !e.ends_with("target") && !e.ends_with(".git") { walk(&e, out) } }
            else if e.extension().is_some_and(|x| x == "rs" || x == "toml") { *out += &fs::read_to_string(&e).unwrap_or_default(); }
        }
    }
    let mut s = String::new();
    for v in t.values() { if let Some(p) = v.get("path").and_then(|p| p.as_str()) { walk(Path::new(p), &mut s) } }
    s
}

fn prelude(tokio: bool) -> String {
    let run = if tokio {
        // A static is never dropped: joining workers during process exit would panic on Windows.
        "static RT: std::sync::OnceLock<tokio::runtime::Runtime> = std::sync::OnceLock::new();\npub fn run<F: std::future::Future>(f: F) -> F::Output { RT.get_or_init(|| tokio::runtime::Builder::new_multi_thread().enable_all().build().unwrap_or_else(|e| fatal(&e.to_string()))).block_on(f) }\n"
    } else { "pub fn run<F: std::future::Future>(f: F) -> F::Output { block_on(f) }\n" };
    format!("#![allow(warnings)]\n{RUNTIME}\n{run}\n{BUILTINS}\n")
}
fn shim(name: &str, params: &str, body: &str) -> String {
    format!("#[no_mangle]\npub unsafe extern \"system\" fn {name}({params}) -> u64 {{ begin(); let g0 = (); let g = &g0; {body} }}\n")
}

fn index(p: &Project, offline: bool, force: bool) -> Res<Value> {
    let cargo = {
        let mut c = p.crates.clone();
        let mut t = toml::Table::new();
        let pk: toml::Table = "name = \"rune-bind-shims\"\nversion = \"0.0.0\"\nedition = \"2021\"\n".parse().unwrap();
        t.insert("package".into(), pk.into());
        t.insert("dependencies".into(), std::mem::take(&mut c).into());
        t.insert("workspace".into(), toml::Table::new().into());
        t.to_string()
    };
    let stamp = fnv(&format!("{VERSION}{cargo}{:?}{}{RUNTIME}{BUILTINS}{}", p.inst.iter().collect::<BTreeMap<_, _>>(), local_sources(&p.crates), prelude(true)));
    let base = glue::base_stamp(&format!("{VERSION}{cargo}{:?}{RUNTIME}{BUILTINS}", p.inst.iter().collect::<BTreeMap<_, _>>()));
    let file = p.work.join("api.json");
    let old = if force { None } else { fs::read(&file).ok().and_then(|b| serde_json::from_slice::<Value>(&b).ok()) };
    if let Some(v) = old.as_ref().filter(|v| v["stamp"] == stamp.as_str()) { return Ok(v.clone()); }
    // When only local crates changed, bindings of registry crates are kept.
    let old = old.filter(|v| v["base"] == base.as_str());
    let local: Vec<String> = p.crates.iter().filter(|c| c.1.get("path").is_some()).map(|c| c.0.replace('-', "_")).collect();
    let w = |e: std::io::Error| e.to_string();
    fs::create_dir_all(p.work.join("src")).map_err(w)?;
    fs::write(p.work.join("Cargo.toml"), cargo).map_err(w)?;
    fs::write(p.work.join("src/lib.rs"), "").map_err(w)?;
    if p.dir.join("Cargo.lock").exists() { fs::copy(p.dir.join("Cargo.lock"), p.work.join("Cargo.lock")).map_err(w)?; }
    let world = world::World::new(p.work.clone(), offline)?;
    // A first pass learns public names for every item.
    let mut names = Gen::new(&world, p.inst.clone());
    for (n, c) in world.direct() { names.krate(&n, c); }
    let mut g = Gen::new(&world, p.inst.clone());
    let mut failed = vec![];
    for (n, c) in world.direct() { if old.is_some() && !local.contains(&n) { continue; } if !g.krate(&n, c) { failed.push(json!({"crate": n, "spec": world.spec(c)})); } }
    g.finish();
    let pre = prelude(world.direct().iter().any(|d| d.0 == "tokio"));
    let apis = g.out;
    let mut names = HashMap::new();
    if let Some(o) = &old { for n in o["api"].as_array().unwrap().iter().filter(|f| !local.iter().any(|l| f["crate"] == l.as_str())).filter_map(|f| f["name"].as_str()) { *names.entry(n[3..].to_string()).or_insert(0) += 1; } }
    let ids: Vec<String> = apis.iter().map(|a| {
        let mut s: String = a.path.chars().map(|c| if c.is_ascii_alphanumeric() { c } else { '_' }).collect();
        s.truncate(120);
        let n = names.entry(s.clone()).or_insert(0); *n += 1;
        if *n > 1 { format!("rs_{s}_{n}") } else { format!("rs_{s}") }
    }).collect();
    // Every variant is checked at once; the first one rustc accepts is used.
    let mut alive: Vec<Vec<bool>> = apis.iter().map(|a| vec![true; a.variants.len()]).collect();
    let mut why: Vec<String> = apis.iter().map(|a| a.reason.clone()).collect();
    eprintln!("  checking {} candidate bindings with rustc", apis.iter().filter(|a| !a.variants.is_empty()).count());
    for round in 0.. {
        let mut src = pre.clone();
        let mut lines = vec![];
        let first = pre.matches('\n').count();
        let mut at = first;
        for (i, a) in apis.iter().enumerate() {
            for (j, v) in a.variants.iter().enumerate().filter(|v| alive[i][v.0]) {
                let t = shim(&format!("{}__v{j}", ids[i]), &v.params, &v.body);
                at += t.matches('\n').count();
                src += &t;
                lines.push((at, (i, j)));
            }
        }
        if round > 60 { return Err("bindings did not converge".into()); }
        fs::write(p.work.join("src/lib.rs"), &src).map_err(w)?;
        let mut c = Command::new("cargo");
        c.args(["check", "--message-format=json", "--manifest-path"]).arg(p.work.join("Cargo.toml"));
        if offline { c.arg("--offline"); }
        let o = c.output().map_err(w)?;
        if o.status.success() { break; }
        let mut bad: BTreeMap<(usize, usize), String> = BTreeMap::new();
        let mut other = String::new();
        for l in String::from_utf8_lossy(&o.stdout).lines() {
            let Ok(m) = serde_json::from_str::<Value>(l) else { continue };
            let m = &m["message"];
            if m["level"] != "error" { continue; }
            let mut hit = false;
            for s in m["spans"].as_array().into_iter().flatten() {
                let mut s = s;
                while !s["expansion"].is_null() { s = &s["expansion"]["span"]; }
                if !s["file_name"].as_str().unwrap_or("").replace('\\', "/").ends_with("src/lib.rs") { continue; }
                let ln = s["line_start"].as_u64().unwrap() as usize;
                let k = lines.partition_point(|x| x.0 < ln);
                if let Some(x) = lines.get(k) { if ln > first {
                    bad.entry(x.1).or_insert_with(|| m["message"].as_str().unwrap_or("").lines().next().unwrap_or("").into()); hit = true; } }
            }
            if !hit { other += m["rendered"].as_str().unwrap_or(""); }
        }
        if bad.is_empty() { return Err(format!("cargo check failed:\n{other}{}", String::from_utf8_lossy(&o.stderr))); }
        eprintln!("  round {}: {} rejected", round + 1, bad.len());
        for ((i, j), m) in bad { alive[i][j] = false; why[i] = format!("rustc: {m}"); }
    }
    let todo = glue::pending(&local_sources(&p.crates));
    for (i, a) in apis.iter().enumerate() {
        if a.krate == "glue" && a.path.strip_prefix("glue::").is_some_and(|n| todo.contains(n)) { alive[i].fill(false); why[i] = "scaffolded but not written yet: fill the block in the glue crate, then run rune-bind glue-check".into(); }
    }
    let mut api: Vec<Value> = apis.iter().enumerate().map(|(i, a)| match alive[i].iter().position(|x| *x).map(|j| &a.variants[j]) {
        Some(v) => json!({"def": a.def, "crate": a.krate, "path": a.path, "name": ids[i], "sig": a.sig, "doc": a.doc, "args": v.words, "params": v.params, "body": v.body, "note": v.note}),
        None => json!({"def": a.def, "crate": a.krate, "path": a.path, "name": null, "sig": a.sig, "doc": a.doc, "reason": why[i]}),
    }).collect();
    if let Some(o) = &old {
        let keep = |k: &str| o[k].as_array().into_iter().flatten().filter(|f| !local.iter().any(|l| f["crate"] == l.as_str())).cloned().collect::<Vec<_>>();
        let mut all = keep("api"); all.append(&mut api); api = all;
        failed.extend(keep("failed"));
    }
    let v = json!({"stamp": stamp, "base": base, "prelude": pre, "failed": failed, "api": api});
    fs::write(&file, serde_json::to_vec(&v).unwrap()).map_err(w)?;
    let one = |s: &str| s.replace(['\t', '\n', '\r'], " ");
    let mut tsv = String::new();
    for f in v["api"].as_array().unwrap().iter().filter(|f| !f["name"].is_null()) {
        tsv += &format!("{}\t{}\t{}\t{}\n", f["path"].as_str().unwrap(), words(f).join(", "), one(f["sig"].as_str().unwrap()), one(f["doc"].as_str().unwrap_or("")));
    }
    fs::write(p.work.join("complete.tsv"), tsv).map_err(w)?;
    Ok(v)
}

fn report(i: &Value, reasons: bool) {
    // A definition counts once, however many types or instantiations expose it.
    let mut defs: BTreeMap<&str, BTreeMap<&str, (bool, &str, &str)>> = BTreeMap::new();
    let mut calls: BTreeMap<&str, (usize, usize)> = BTreeMap::new();
    for f in i["api"].as_array().unwrap() {
        let k = f["crate"].as_str().unwrap();
        let ok = !f["name"].is_null();
        let c = calls.entry(k).or_default();
        c.1 += 1; c.0 += ok as usize;
        let e = defs.entry(k).or_default().entry(f["def"].as_str().unwrap()).or_insert((false, f["path"].as_str().unwrap(), f["reason"].as_str().unwrap_or("")));
        e.0 |= ok;
    }
    println!("| crate | API bound | API total | % | call forms bound | call forms total |\n|---|---:|---:|---:|---:|---:|");
    for (k, d) in &defs {
        let b = d.values().filter(|x| x.0).count();
        println!("| {k} | {b} | {} | {:.1} | {} | {} |", d.len(), b as f64 * 100.0 / d.len() as f64, calls[k].0, calls[k].1);
    }
    for f in i["failed"].as_array().unwrap() { println!("| {} | rustdoc failed | | | | |", f["crate"].as_str().unwrap()); }
    if reasons { for (k, d) in &defs {
        println!("\n{k}:");
        for (_, p, r) in d.values().filter(|x| !x.0) { println!("  {p}: {r}"); }
    } }
}

/// Replaces every `rust[path](args)` with an `xcall`, keeping line numbers. Errors carry their line.
fn rewrite(i: &Value, src: &str) -> Result<(String, Vec<String>), Vec<(usize, String)>> {
    let mut by: HashMap<&str, (&str, usize)> = HashMap::new();
    let mut unavailable = HashMap::new();
    for f in i["api"].as_array().unwrap() {
        let k = f["path"].as_str().unwrap();
        match f["name"].as_str() { Some(n) => { by.insert(k, (n, words(f).len())); } None => { unavailable.insert(k, f["reason"].as_str().unwrap()); } }
    }
    let builtin: Vec<(String, usize)> = BUILTINS.lines().filter_map(|l| l.split(" fn ").nth(1)).map(|l| {
        let (n, r) = l.split_once('(').unwrap(); (n.to_string(), r.split(')').next().unwrap().matches(':').count()) }).collect();
    for (n, c) in &builtin { by.insert(n, (n, *c)); }

    let mut existing = 0;
    let mut last_ext = None;
    let mut at = 0;
    while let Some(s) = src[at..].find("ext[") {
        let s = at + s;
        let e = s + src[s..].find(']').ok_or_else(|| vec![(1, "unterminated ext[".to_string())])?;
        if let Some((_, l)) = src[s..e].split_once(':') { existing += l.split(',').count(); }
        at = e + 1;
        last_ext = Some(at);
    }
    let mut used: Vec<String> = vec![];
    let mut errs = vec![];
    let mut out = String::new();
    let mut pos = 0;
    while let Some(s) = src[pos..].find("rust[").map(|x| x + pos) {
        let line = src[..s].matches('\n').count() + 1;
        // `ext[rust:` never matches; only a call may follow the closing bracket.
        let (mut d, mut e) = (0i32, s + 4);
        for (k, c) in src[s + 4..].char_indices() { if c == '[' { d += 1 } if c == ']' { d -= 1; if d == 0 { e = s + 4 + k; break; } } }
        let path = src[s + 5..e.max(s + 5)].trim();
        out += &src[pos..s];
        pos = e + 1;
        let rest = src[pos..].trim_start();
        if !rest.starts_with('(') { errs.push((line, format!("expected ( after rust[{path}]"))); continue; }
        let open = src.len() - rest.len();
        let close = open + rest.find(')').ok_or_else(|| vec![(line, "unterminated call".to_string())])?;
        let args: Vec<&str> = src[open + 1..close].split(',').map(str::trim).filter(|a| !a.is_empty()).collect();
        pos = close + 1;
        let Some((n, arity)) = by.get(path) else {
            errs.push((line, match unavailable.get(path) { Some(r) if r.starts_with("scaffolded") => format!("{path}: {r}"), Some(r) => format!("{path} cannot be called directly: {r}. Write it in Rust with: rune-bind glue Rune.toml \"{path}\""), None => {
                let l = types::last(path); let near: Vec<_> = by.keys().filter(|k| types::last(k) == l).take(5).copied().collect();
                let hint = if path.starts_with("glue::") { format!("; create it with: rune-bind glue Rune.toml {path} --want \"...\"") } else { String::new() };
                format!("unknown Rust path {path}{hint}{}", if near.is_empty() { String::new() } else { format!("; similar: {}", near.join(", ")) }) } }));
            continue;
        };
        if args.len() != *arity {
            let f = i["api"].as_array().unwrap().iter().find(|f| f["path"] == path);
            errs.push((line, format!("{path} takes {arity} arguments ({}), got {}", f.map(|f| words(f).join(", ")).unwrap_or_default(), args.len())));
            continue;
        }
        let k = used.iter().position(|u| u == n).unwrap_or_else(|| { used.push(n.to_string()); used.len() - 1 });
        out += &format!("xcall({}{}{})", existing + k, if args.is_empty() { "" } else { "," }, args.join(","));
    }
    out += &src[pos..];
    if !errs.is_empty() { return Err(errs); }
    if used.is_empty() { return Ok((out, used)); }
    let ext = format!(" ext[rust:{}]", used.join(","));
    let head = last_ext.or_else(|| out.find("cap[").and_then(|c| out[c..].find(']').map(|e| c + e + 1)));
    match head {
        // Everything before the first call is copied verbatim, so header offsets still hold.
        Some(h) => out.insert_str(h, &ext),
        None => { let h = out.find("r4 named").ok_or_else(|| vec![(1, "entry must start with `r4 named`".to_string())])? + 8; out.insert_str(h, &format!(" cap[ffi]{ext}")); }
    }
    Ok((out, used))
}

/// Editor support: checks a buffer against the existing index without touching Cargo.
fn check(p: &Project, file: &str) -> Res<()> {
    let i: Value = fs::read(p.work.join("api.json")).ok().and_then(|b| serde_json::from_slice(&b).ok()).ok_or("not indexed yet: run rune-bind index")?;
    let src = fs::read_to_string(file).map_err(|e| e.to_string())?;
    println!("{}", match rewrite(&i, &src) {
        Ok((t, _)) => json!({"ok": true, "text": t}),
        Err(e) => json!({"ok": false, "errors": e.iter().map(|(l, m)| json!({"line": l, "message": m})).collect::<Vec<_>>()}),
    });
    Ok(())
}

fn expand(p: &Project, offline: bool) -> Res<PathBuf> {
    let i = index(p, offline, false)?;
    let src = fs::read_to_string(&p.entry).map_err(|e| format!("{}: {e}", p.entry.display()))?;
    let (out, used) = rewrite(&i, &src).map_err(|e| format!("{}\n  {}", p.entry.display(), e.iter().map(|(l, m)| format!("line {l}: {m}")).collect::<Vec<_>>().join("\n  ")))?;
    if used.is_empty() { return Err("no rust[...] calls found in the entry file".into()); }
    let dir = p.work.join("app");
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let mut bridge = i["prelude"].as_str().unwrap().replacen("#![allow(warnings)]\n", "", 1);
    for f in i["api"].as_array().unwrap() {
        if f["name"].as_str().is_some_and(|n| used.iter().any(|u| u == n)) { bridge += &shim(f["name"].as_str().unwrap(), f["params"].as_str().unwrap(), f["body"].as_str().unwrap()); }
    }
    let deps: String = p.crates.iter().map(|(k, v)| format!("{k} = {v}\n")).collect();
    let man = format!("[package]\nname = \"{}\"\nentry = \"main.rn\"\ncapabilities = \"{}\"\nopt = {}\n\n[rust-crates]\n{deps}\n[rust-bridge]\nsource = \"bridge.rs\"\ncargo_lock = \"Cargo.lock\"\n", p.name, p.caps, p.opt);
    for (n, t) in [("main.rn", out), ("bridge.rs", bridge), ("Rune.toml", man)] { fs::write(dir.join(n), t).map_err(|e| e.to_string())?; }
    fs::copy(p.work.join("Cargo.lock"), dir.join("Cargo.lock")).map_err(|e| e.to_string())?;
    Ok(dir)
}

fn build(p: &Project, a: &[String], offline: bool, opt: bool) -> Res<()> {
    let dir = expand(p, offline)?;
    let root = std::env::current_exe().ok().into_iter().chain(std::env::current_dir().ok())
        .flat_map(|d| d.ancestors().map(Path::to_path_buf).collect::<Vec<_>>())
        .find(|d| d.join("tools/rune_rust_static.ps1").exists()).ok_or("run rune-bind from inside the RuneSys repository")?;
    let out = match a.iter().position(|x| x == "-o").and_then(|i| a.get(i + 1)) { Some(o) => std::env::current_dir().unwrap().join(o), None => p.dir.join(format!("{}.exe", p.name)) };
    let mut c = Command::new("powershell");
    c.args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-File"]).arg(root.join("tools/rune_rust_static.ps1"))
        .arg("-Manifest").arg(dir.join("Rune.toml")).arg("-Output").arg(&out).arg("-WorkDir").arg(p.work.join(if opt { "link-opt" } else { "link" }));
    if opt { c.arg("-Opt"); }
    if offline { c.arg("-Offline"); }
    let s = c.status().map_err(|e| format!("cannot run powershell: {e}"))?;
    if s.success() { Ok(()) } else { Err("build failed".into()) }
}
