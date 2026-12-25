use std::env;
use std::fs;

fn main() {
    let out_dir = env::var("OUT_DIR").unwrap();
    let fast = env::var("CARGO_FEATURE_FAST").is_ok();
    let seed = if fast { 17 } else { 3 };
    fs::write(format!("{}/gen_const.rs", out_dir), format!("pub const GEN_SEED: u64 = {};\n", seed)).unwrap();
    if fast {
        println!("cargo::rustc-cfg=has_fast_hash");
    }
    println!("cargo::rustc-env=BUILD_BONUS=5");
    println!("cargo::rustc-link-lib=kernel32");
    println!("cargo::rerun-if-changed=build.rs");
}
