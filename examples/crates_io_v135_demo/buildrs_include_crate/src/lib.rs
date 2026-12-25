use core::hash::Hasher;

#[cfg(rune_fast_path)]
fn fast_path_bonus() -> u64 {
    10
}

#[cfg(not(rune_fast_path))]
fn fast_path_bonus() -> u64 {
    999
}

#[cfg(abi_mode = "native")]
fn abi_bonus() -> u64 {
    20
}

#[cfg(not(abi_mode = "native"))]
fn abi_bonus() -> u64 {
    888
}

pub fn buildrs_include_demo() -> u64 {
    // 1. build.rs cargo:rustc-cfg / cargo::rustc-cfg conditional compilation
    if fast_path_bonus() != 10 {
        return 101;
    }
    if abi_bonus() != 20 {
        return 102;
    }
    if !cfg!(rune_fast_path) || !cfg!(abi_mode = "native") {
        return 103;
    }

    // 2. build.rs cargo:rustc-env / cargo::rustc-env + Cargo manifest env! & option_env!
    if env!("RUNE_BUILD_TAG") != "v135_ok" {
        return 104;
    }
    if env!("RUNE_TARGET_BITS") != "64" {
        return 105;
    }
    if env!("CARGO_PKG_VERSION") != "0.2.5" {
        return 106;
    }
    if option_env!("RUNE_BUILD_TAG").is_none() {
        return 107;
    }
    if option_env!("RUNE_MISSING_VAR_XYZ").is_some() {
        return 108;
    }

    // 3. Compile-time include_str! & include_bytes!
    let banner = include_str!("banner.txt");
    if banner != "RuneSys-v135" {
        return 109;
    }
    let magic = include_bytes!("magic.bin");
    if magic.len() != 4 || magic[0] != 65 || magic[3] != 68 {
        return 110;
    }

    // 4. Unmodified crates.io adler2 + fnv regression check
    let a = adler2::adler32_slice(b"Wikipedia");
    if a != 0x11E60398 {
        return 111;
    }
    let mut h = fnv::FnvHasher::default();
    h.write(b"foobar");
    if h.finish() != 0x85944171f73967e8 {
        return 112;
    }

    42
}
