use std::{env, path::PathBuf, process::Command};

fn main() {
    assert_eq!(env::var("TARGET").unwrap(), "x86_64-pc-windows-msvc");
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../..");
    let src = root.join("examples/r4_mathlib_dll.rn");
    let compiler = root.join("runec.exe");
    let dll = PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("rune_math.dll");
    println!("cargo:rerun-if-changed={}", src.display());
    println!("cargo:rerun-if-changed={}", compiler.display());
    let result = Command::new(&compiler)
        .current_dir(&root)
        .args([
            "build",
            "examples/r4_mathlib_dll.rn",
            "--dll",
            "--opt",
            "-o",
        ])
        .arg(&dll)
        .output()
        .expect("build RuneSys with bootstrap/verify.ps1 -BuildOnly");
    assert!(result.status.success(), "runec failed: {result:?}");
    println!("cargo:rustc-env=RUNE_DLL={}", dll.display());
    println!("cargo:rustc-env=RUNE_SOURCE={}", src.display());
}
