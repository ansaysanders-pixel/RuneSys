use std::{env, fs, path::PathBuf, process::Command};
fn main() {
    let package = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").unwrap());
    let library = package.join("src/lib.rn").is_file();
    let compiler = env::var_os("RUNEC").map(PathBuf::from).unwrap_or_else(|| {
        package
            .join(if library { "../../.." } else { "../.." })
            .join(format!("runec{}", env::consts::EXE_SUFFIX))
    });
    let source = if library {
        package.join("src/lib.rn")
    } else {
        env::var_os("RUNE_APP")
            .map(PathBuf::from)
            .unwrap_or_else(|| package.join("src/main.rn"))
    };
    println!("cargo:rerun-if-env-changed=RUNEC");
    if !library {
        println!("cargo:rerun-if-env-changed=RUNE_APP");
    }
    println!("cargo:rerun-if-changed={}", compiler.display());
    println!("cargo:rerun-if-changed={}", source.display());
    let output = Command::new(&compiler)
        .arg("rust")
        .arg(&source)
        .output()
        .unwrap_or_else(|e| panic!("{}: {e}", compiler.display()));
    if !output.status.success() {
        panic!(
            "{}: {} {}",
            source.display(),
            String::from_utf8_lossy(&output.stdout),
            String::from_utf8_lossy(&output.stderr)
        );
    }
    let code = String::from_utf8(output.stdout).expect("runec rust output");
    let raw = fs::read_to_string(&source).unwrap();
    assert_eq!(
        raw.lines().count(),
        code.lines().count(),
        "source map drift in {}",
        source.display()
    );
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    fs::write(out.join("program.rs"), code).unwrap();
    fs::write(out.join("program.source"), source.display().to_string()).unwrap();
}
