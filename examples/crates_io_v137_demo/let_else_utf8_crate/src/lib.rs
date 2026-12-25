use core::hash::Hasher;

fn unwrap_or_default_let_else(opt: Option<u64>, fallback: u64) -> u64 {
    let Some(v) = opt else {
        return fallback;
    };
    v + 1
}

fn unwrap_ok_let_else(res: Result<u64, u64>) -> u64 {
    let Ok(x) = res else {
        return 777;
    };
    x * 2
}

pub fn let_else_utf8_demo() -> u64 {
    // 1. Subsystem 1: Rust 1.65+ `let pat = expr else { diverge };`
    if unwrap_or_default_let_else(Some(9), 100) != 10 {
        return 101;
    }
    if unwrap_or_default_let_else(None, 100) != 100 {
        return 102;
    }
    if unwrap_ok_let_else(Ok(21)) != 42 {
        return 103;
    }
    if unwrap_ok_let_else(Err(5)) != 777 {
        return 104;
    }

    // 2. Subsystem 5: Full 1/2/3/4-byte RFC 3629 UTF-8 validation (including 4-byte emoji U+1F980)
    // "A" (0x41) + "é" (0xC3 0xA9) + "中" (0xE4 0xB8 0xAD) + "🦀" (0xF0 0x9F 0xA6 0x80) = 10 bytes, 4 chars
    let mixed: &[u8] = &[0x41, 0xC3, 0xA9, 0xE4, 0xB8, 0xAD, 0xF0, 0x9F, 0xA6, 0x80];
    if !core::str::from_utf8(mixed).is_ok() {
        return 105;
    }
    // Truncated 4-byte sequence and out-of-range 0xF5 lead byte must fail
    if !core::str::from_utf8(&[0xF0, 0x9F, 0xA6]).is_err() {
        return 106;
    }
    if !core::str::from_utf8(&[0xF5, 0x80, 0x80, 0x80]).is_err() {
        return 107;
    }

    // 3. Subsystem 5: str::chars().count() & str::is_char_boundary on multi-byte UTF-8
    let s = unsafe { core::str::from_utf8_unchecked(mixed) };
    if s.len() != 10 {
        return 108;
    }
    if s.chars().count() != 4 {
        return 109;
    }
    if !s.is_char_boundary(0) || !s.is_char_boundary(1) || !s.is_char_boundary(3) || !s.is_char_boundary(6) || !s.is_char_boundary(10) {
        return 110;
    }
    if s.is_char_boundary(2) || s.is_char_boundary(7) {
        return 111;
    }

    // 4. Unmodified crates.io adler2 + fnv regression check
    let a = adler2::adler32_slice(b"Wikipedia");
    if a != 0x11E60398 {
        return 112;
    }
    let mut h = fnv::FnvHasher::default();
    h.write(b"foobar");
    if h.finish() != 0x85944171f73967e8 {
        return 113;
    }

    42
}
