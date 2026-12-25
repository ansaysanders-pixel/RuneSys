use core::hash::Hasher;

const COMPILE_LINE: u32 = line!();

fn classify_slice(s: &[u8]) -> u64 {
    match s {
        [] => 10,
        [x] => (x as u64) + 100,
        [0x7F, b] => (b as u64) + 200,
        [a, b] => (a as u64) * 10 + (b as u64),
        [first, mid @ .., last] if first == 1 => {
            (first as u64) + (last as u64) + (mid.len() as u64) * 100
        }
        [head, rest @ ..] => (head as u64) + (rest.len() as u64) * 10,
    }
}

pub fn slice_pat_macros_demo() -> u64 {
    // 1. Slice patterns in match
    if classify_slice(b"") != 10 {
        return 101;
    }
    if classify_slice(b"A") != 165 {
        return 102;
    }
    if classify_slice(&[0x7F, 9]) != 209 {
        return 103;
    }
    if classify_slice(&[3, 4]) != 34 {
        return 104;
    }
    // [1, 2, 3, 4, 5] -> first=1, mid=[2,3,4] (len 3), last=5 => 1 + 5 + 300 = 306
    if classify_slice(&[1, 2, 3, 4, 5]) != 306 {
        return 105;
    }
    // [9, 8, 7, 6] -> head=9, rest=[8,7,6] (len 3) => 9 + 30 = 39
    if classify_slice(&[9, 8, 7, 6]) != 39 {
        return 106;
    }

    // 2. Built-in Rust compiler macros: concat!, stringify!, env!, file!, module_path!, line!
    let c = concat!("rune", "_", "v", 134);
    if c != "rune_v134" {
        return 107;
    }
    let st = stringify!(alpha);
    if st != "alpha" {
        return 108;
    }
    let pkg = env!("CARGO_PKG_NAME");
    if pkg != "slice_pat_macros_crate" {
        return 109;
    }
    let ver = env!("CARGO_PKG_VERSION");
    if ver != "0.1.0" {
        return 110;
    }
    let mp = module_path!();
    if mp != "slice_pat_macros_crate" {
        return 111;
    }
    let fl = file!();
    if !fl.ends_with("lib.rs") {
        return 112;
    }
    if COMPILE_LINE == 0 || line!() <= COMPILE_LINE {
        return 113;
    }

    // 3. Unmodified crates.io adler2 + fnv regression check
    let a = adler2::adler32_slice(b"Wikipedia");
    if a != 0x11E60398 {
        return 114;
    }
    let mut h = fnv::FnvHasher::default();
    h.write(b"foobar");
    if h.finish() != 0x85944171f73967e8 {
        return 115;
    }

    42
}
