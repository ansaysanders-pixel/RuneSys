fn main() {
    println!("cargo:rustc-cfg=rune_fast_path");
    println!("cargo::rustc-cfg=abi_mode=\"native\"");
    println!("cargo:rustc-env=RUNE_BUILD_TAG=v135_ok");
    println!("cargo::rustc-env=RUNE_TARGET_BITS=64");
}
