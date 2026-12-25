//! Scaffolds, fills and checks local Rust glue for APIs that cannot be bound directly.
use crate::{fnv, index, types, Project, Res};
use serde_json::Value;
use std::collections::HashSet;
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

const STUB: &str = "todo!(\"rune-glue\")";
const TRIES: usize = 4;

const RULES: &str = "Rules for the function:
- Plain Rust, `pub fn`, no generic parameters, no lifetimes in the return type unless they come from an argument.
- Arguments may be integers, bool, f64, &str, &[u8], Vec<T>, Option<T>, &T / &mut T of a public struct, impl Fn(..).
- Return an integer, String, Vec<u8>, a public struct (becomes a handle), Vec<T>, Option<T>, or Result<T, String>.
- Return errors as Err(String). Do not unwrap: a panic ends the whole program.
- Macros, derives, concrete generic types and helper structs go inside the same marked block.
- Any unsafe block needs a SAFETY comment stating why it holds.
- `async fn` is awaited at the call site and needs tokio in [rust-crates].";

fn open_mark(n: &str) -> String { format!("// <rune-glue {n}>") }
fn close_mark(n: &str) -> String { format!("// </rune-glue {n}>") }

/// Glue functions that were scaffolded but not written yet.
pub fn pending(src: &str) -> HashSet<String> {
    src.split("// <rune-glue ").skip(1).filter_map(|b| {
        let (n, rest) = b.split_once('>')?;
        rest.split("// </rune-glue").next()?.contains(STUB).then(|| n.to_string())
    }).collect()
}

fn ident(path: &str) -> String {
    let mut s = String::new();
    let mut depth = 0;
    for c in path.trim_start_matches("unsafe ").trim_end_matches('!').chars() {
        match c { '<' => depth += 1, '>' => depth -= 1, _ if depth > 0 => {}, c if c.is_ascii_alphanumeric() => s.push(c.to_ascii_lowercase()), _ => if !s.ends_with('_') { s.push('_') } }
    }
    let s = s.trim_matches('_').to_string();
    if s.is_empty() || s.starts_with(|c: char| c.is_ascii_digit()) { format!("f_{s}") } else { s }
}

/// Creates the glue crate if needed and gives it every registry dependency of the project.
fn ensure(p: &mut Project, manifest: &str) -> Res<PathBuf> {
    let e = |e: std::io::Error| e.to_string();
    if !p.crates.contains_key("glue") {
        let t = fs::read_to_string(manifest).map_err(e)?;
        let at = t.find("[rust-crates]").ok_or("missing [rust-crates]")? + "[rust-crates]".len();
        fs::write(manifest, format!("{}\nglue = {{ path = \"glue\" }}{}", &t[..at], &t[at..])).map_err(e)?;
        let dir = p.dir.join("glue").to_string_lossy().replace('\\', "/");
        let v: toml::Table = toml::Table::from_iter([("path".to_string(), toml::Value::from(dir))]);
        p.crates.insert("glue".into(), v.into());
    }
    let dir = PathBuf::from(p.crates["glue"].get("path").and_then(|x| x.as_str()).ok_or("the crate named `glue` must be a local path")?);
    fs::create_dir_all(dir.join("src")).map_err(e)?;
    let cargo = dir.join("Cargo.toml");
    let mut t: toml::Table = if cargo.exists() { fs::read_to_string(&cargo).map_err(e)?.parse().map_err(|e| format!("{}: {e}", cargo.display()))? }
        else { "[package]\nname = \"glue\"\nversion = \"0.1.0\"\nedition = \"2021\"\npublish = false\n\n[workspace]\n".parse().unwrap() };
    let deps = t.entry("dependencies").or_insert(toml::Table::new().into()).as_table_mut().ok_or("[dependencies] must be a table")?;
    let mut changed = !cargo.exists();
    for (k, v) in &p.crates { if k != "glue" && !deps.contains_key(k) { deps.insert(k.clone(), v.clone()); changed = true; } }
    if changed { fs::write(&cargo, t.to_string()).map_err(e)?; }
    let lib = dir.join("src/lib.rs");
    if !lib.exists() { fs::write(&lib, "//! Rust code exported to RuneSys by rune-bind. Call it as `rust[glue::name](..)`.\n").map_err(e)?; }
    Ok(lib)
}

/// Compiles the glue crate alone, which is much faster than re-indexing.
fn compile(p: &Project, lib: &Path, offline: bool) -> Res<Result<(), String>> {
    let mut c = Command::new("cargo");
    c.args(["check", "--message-format=json", "--manifest-path"]).arg(lib.parent().unwrap().parent().unwrap().join("Cargo.toml")).arg("--target-dir").arg(p.work.join("target"));
    if offline { c.arg("--offline"); }
    let o = c.output().map_err(|e| format!("cannot run cargo: {e}"))?;
    if o.status.success() { return Ok(Ok(())); }
    let errs: String = String::from_utf8_lossy(&o.stdout).lines().filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .filter(|m| m["message"]["level"] == "error").filter_map(|m| m["message"]["rendered"].as_str().map(String::from)).collect();
    Ok(Err(if errs.is_empty() { String::from_utf8_lossy(&o.stderr).into() } else { errs }))
}

/// Swaps the text between a function's markers.
fn replace(src: &str, n: &str, body: &str) -> Res<String> {
    let (o, c) = (open_mark(n), close_mark(n));
    let s = src.find(&o).ok_or(format!("no block for {n}"))? + o.len();
    let e = s + src[s..].find(&c).ok_or(format!("unclosed block for {n}"))?;
    Ok(format!("{}\n{}\n{}", &src[..s], body.trim(), &src[e..]))
}

/// The code in an assistant's reply: the last fenced block, or the whole reply.
fn code(reply: &str) -> &str {
    let parts: Vec<&str> = reply.split("```").collect();
    if parts.len() < 3 { return reply.trim(); }
    let b = parts[(parts.len() - 1) / 2 * 2 - 1];
    b.split_once('\n').map(|x| if x.0.trim().chars().all(|c| c.is_ascii_alphanumeric()) { x.1 } else { b }).unwrap_or(b).trim()
}

fn ask(cmd: &str, dir: &Path, prompt: &str) -> Res<String> {
    let mut c = if cfg!(windows) { let mut c = Command::new("cmd"); c.args(["/C", cmd]); c } else { let mut c = Command::new("sh"); c.args(["-c", cmd]); c };
    let mut ch = c.current_dir(dir).stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().map_err(|e| format!("cannot run AI command: {e}"))?;
    // A command that ignores its input closes the pipe early; its exit status decides.
    let mut pipe = ch.stdin.take().unwrap();
    let text = prompt.as_bytes().to_vec();
    let t = std::thread::spawn(move || { let _ = pipe.write_all(&text); });
    let o = ch.wait_with_output().map_err(|e| e.to_string())?;
    let _ = t.join();
    if !o.status.success() { return Err(format!("AI command failed: {}", o.status)); }
    Ok(String::from_utf8_lossy(&o.stdout).into())
}

/// `rune-bind glue <Rune.toml> <path> [--want text] [--ai command] [--offline]`
pub fn run(p: &mut Project, manifest: &str, path: &str, want: Option<&str>, ai: Option<&str>, offline: bool) -> Res<()> {
    let own = path.strip_prefix("glue::");
    let n = own.map(ident).unwrap_or_else(|| ident(path));
    let known = if own.is_some() { None } else {
        let i = index(p, offline, false)?;
        let l: Vec<Value> = i["api"].as_array().unwrap().iter().filter(|f| f["path"] == path || (f["name"].is_null() && types::last(f["path"].as_str().unwrap()) == path)).cloned().collect();
        if l.is_empty() && want.is_none() { return Err(format!("{path} is not in the index; use glue::<name> with --want \"what it should do\"")); }
        l.into_iter().next()
    };
    if let Some(f) = &known {
        if !f["name"].is_null() { println!("{path} is already callable: rust[{path}]({})", crate::words(f).join(", ")); return Ok(()); }
    }
    let lib = ensure(p, manifest)?;
    let mut src = fs::read_to_string(&lib).map_err(|e| e.to_string())?;
    let field = |k: &str| known.as_ref().and_then(|f| f[k].as_str()).filter(|s| !s.is_empty());
    if !src.contains(&open_mark(&n)) {
        let mut d = String::new();
        if let Some(f) = &known { d += &format!("/// Wraps `{}`: `{}`\n", f["path"].as_str().unwrap(), field("sig").unwrap_or("")); }
        if let Some(r) = field("reason") { d += &format!("/// Not bound automatically: {r}\n"); }
        if let Some(w) = want { d += &format!("/// Wanted: {}\n", w.replace('\n', " ")); }
        src += &format!("\n{}\n{d}pub fn {n}() {{ {STUB} }}\n{}\n", open_mark(&n), close_mark(&n));
        fs::write(&lib, &src).map_err(|e| e.to_string())?;
    } else if !pending(&src).contains(&n) && ai.is_none() {
        println!("glue::{n} is already written");
        return check(p, &lib, offline);
    }
    let block = src.split(&open_mark(&n)).nth(1).and_then(|b| b.split(&close_mark(&n)).next()).unwrap_or("").trim().to_string();
    let deps = p.crates.keys().filter(|k| *k != "glue").cloned().collect::<Vec<_>>().join(", ");
    let prompt = format!("Write the Rust function `{n}` for the crate at {}.\nIt is called from a RuneSys program as rust[glue::{n}](..). Available crates: {deps}.\n\nCurrent block:\n{block}\n\n{RULES}\n\nThe rest of the file, for reference:\n{}\n", lib.display(), src);
    let Some(ai) = ai else {
        println!("{prompt}\nReplace the text between `{}` and `{}`, then run: rune-bind glue-check {manifest}", open_mark(&n), close_mark(&n));
        return Ok(());
    };
    let mut ask_for = format!("{prompt}\nReply with only the Rust code for this block, in one ```rust fence.");
    let mut last = String::new();
    for t in 1..=TRIES {
        eprintln!("  asking the AI command for glue::{n} (attempt {t})");
        let reply = ask(ai, &p.dir, &ask_for)?;
        let body = code(&reply);
        last = if body.contains("rune-glue") || !body.contains(&format!("fn {n}")) { format!("the reply must define `pub fn {n}` and must not contain the block markers") } else {
            fs::write(&lib, replace(&src, &n, body)?).map_err(|e| e.to_string())?;
            match compile(p, &lib, offline)? {
                Ok(()) => return check(p, &lib, offline),
                Err(e) => e,
            }
        };
        ask_for = format!("{prompt}\nThis attempt was rejected:\n```rust\n{body}\n```\n{last}\nReply with only the corrected Rust code for the block, in one ```rust fence.");
    }
    // A broken crate would block every other binding, so the previous text goes back.
    fs::write(&lib, &src).map_err(|e| e.to_string())?;
    Err(format!("glue::{n} still fails after {TRIES} attempts; the stub was restored\n{last}"))
}

/// Compiles the glue crate, refreshes its bindings and lists what RuneSys can call.
pub fn check(p: &Project, lib: &Path, offline: bool) -> Res<()> {
    compile(p, lib, offline)?.map_err(|e| format!("glue does not compile:\n{e}"))?;
    let i = index(p, offline, false)?;
    let mut bad = 0;
    for f in i["api"].as_array().unwrap().iter().filter(|f| f["crate"] == "glue") {
        let path = f["path"].as_str().unwrap();
        if f["name"].is_null() { bad += 1; println!("-  {path}: {}", f["reason"].as_str().unwrap()); } else { println!("rust[{path}]({})", crate::words(f).join(", ")); }
    }
    if bad > 0 { println!("{bad} item(s) are not callable yet"); }
    Ok(())
}
pub fn library(p: &Project) -> Res<PathBuf> {
    p.crates.get("glue").and_then(|g| g.get("path")).and_then(|x| x.as_str()).map(|d| Path::new(d).join("src/lib.rs")).ok_or("no local crate named `glue` in [rust-crates]".into())
}
/// Identifies the project apart from its editable local crates.
pub fn base_stamp(parts: &str) -> String { fnv(&format!("base{parts}")) }

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn names() {
        assert_eq!(ident("rusqlite::params!"), "rusqlite_params");
        assert_eq!(ident("unsafe a::B<Vec<u8>>::go"), "a_b_go");
    }
    #[test]
    fn blocks() {
        let s = format!("x\n{}\npub fn a() {{ {STUB} }}\n{}\ny", open_mark("a"), close_mark("a"));
        assert!(pending(&s).contains("a"));
        let t = replace(&s, "a", "pub fn a() {}").unwrap();
        assert!(pending(&t).is_empty() && t.starts_with("x\n") && t.ends_with("\ny"));
    }
    #[test]
    fn replies() {
        assert_eq!(code("text\n```rust\nfn a() {}\n```\nbye"), "fn a() {}");
        assert_eq!(code("fn a() {}\n"), "fn a() {}");
    }
}
