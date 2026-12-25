use core::hash::Hasher;

pub fn matches_utf8_rawptr_demo() -> u64 {
    // 1. Built-in matches! (ranges, OR-patterns, Option + guard, slice patterns) & dbg!
    let x: u64 = dbg!(4);
    if !matches!(x, 1..=5 | 10) {
        return 101;
    }
    if matches!(x, 6..=9) {
        return 102;
    }
    let opt = Some(12u64);
    if !matches!(opt, Some(v) if v > 10) {
        return 103;
    }
    if matches!(opt, Some(v) if v < 5) {
        return 104;
    }
    let frame: &[u8] = &[0x7F, 1, 2, 3];
    if !matches!(frame, [0x7F, ..]) {
        return 105;
    }

    // 2. Subsystem 6: core::ptr::write_bytes & core::ptr::copy_nonoverlapping + Subsystem 5: core::slice::from_raw_parts
    let mut dst_vec: Vec<u8> = Vec::new();
    dst_vec.resize(6, 0);
    let src = b"Rune64";
    unsafe {
        core::ptr::write_bytes(dst_vec.as_mut_ptr(), 0x41, 6);
        if dst_vec[0] != 0x41 || dst_vec[5] != 0x41 {
            return 106;
        }
        core::ptr::copy_nonoverlapping(src.as_ptr(), dst_vec.as_mut_ptr(), 6);
        let raw_slice = core::slice::from_raw_parts(dst_vec.as_ptr(), 6);
        if raw_slice.len() != 6 || raw_slice[0] != b'R' || raw_slice[5] != b'4' {
            return 107;
        }
        let s_unchecked = core::str::from_utf8_unchecked(raw_slice);
        if s_unchecked != "Rune64" {
            return 108;
        }
    }

    // 3. Subsystem 5: core::str::from_utf8 real UTF-8 validation
    let valid_ascii = core::str::from_utf8(b"Hello");
    if !valid_ascii.is_ok() {
        return 109;
    }
    // Valid 2-byte UTF-8 ("é" = 0xC3 0xA9) + 3-byte UTF-8 ("中" = 0xE4 0xB8 0xAD)
    let valid_utf8 = core::str::from_utf8(&[0xC3, 0xA9, 0xE4, 0xB8, 0xAD]);
    if !valid_utf8.is_ok() {
        return 110;
    }
    // Invalid UTF-8 bytes
    if !core::str::from_utf8(&[0xFF, 0xFE]).is_err() {
        return 111;
    }
    if !core::str::from_utf8(&[0x80]).is_err() {
        return 112;
    }
    if !core::str::from_utf8(&[0xC3]).is_err() {
        return 113;
    }

    // 4. Unmodified crates.io adler2 + fnv regression check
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
