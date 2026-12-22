//! This adapter owns all Rust objects. Word and pointer+length buffer ABIs cross safely.
use core::slice;
use semver::{Version, VersionReq};

#[no_mangle]
pub extern "system" fn decimal_len(value: u64) -> u64 {
    itoa::Buffer::new().format(value).len() as u64
}

#[no_mangle]
pub extern "system" fn display_width(scalar: u64) -> u64 {
    let Ok(code) = u32::try_from(scalar) else {
        return u64::MAX;
    };
    let Some(ch) = char::from_u32(code) else {
        return u64::MAX;
    };
    #[cfg(feature = "text")]
    {
        use unicode_width::UnicodeWidthChar;
        ch.width().map_or(u64::MAX, |w| w as u64)
    }
    #[cfg(not(feature = "text"))]
    {
        u64::from(!ch.is_control())
    }
}

#[no_mangle]
pub extern "system" fn compatible(major: u64, minor: u64, patch: u64) -> u64 {
    let version = Version::new(major, minor, patch);
    u64::from(VersionReq::parse("^1.2.0").is_ok_and(|req| req.matches(&version)))
}

#[no_mangle]
pub unsafe extern "system" fn rune_format_u64_buf(val: u64, dst: *mut u8, cap: usize) -> u64 {
    if dst.is_null() {
        return 0;
    }
    let mut buf = itoa::Buffer::new();
    let s = buf.format(val).as_bytes();
    if s.len() > cap {
        return 0;
    }
    slice::from_raw_parts_mut(dst, s.len()).copy_from_slice(s);
    s.len() as u64
}

#[no_mangle]
pub unsafe extern "system" fn rune_semver_matches_buf(
    req_ptr: *const u8,
    req_len: usize,
    ver_ptr: *const u8,
    ver_len: usize,
) -> u64 {
    if req_ptr.is_null() || ver_ptr.is_null() {
        return 0;
    }
    let Ok(req_s) = core::str::from_utf8(slice::from_raw_parts(req_ptr, req_len)) else {
        return 0;
    };
    let Ok(ver_s) = core::str::from_utf8(slice::from_raw_parts(ver_ptr, ver_len)) else {
        return 0;
    };
    let Ok(req) = VersionReq::parse(req_s) else {
        return 0;
    };
    let Ok(ver) = Version::parse(ver_s) else {
        return 0;
    };
    u64::from(req.matches(&ver))
}

#[no_mangle]
pub unsafe extern "system" fn rune_utf8_width_buf(ptr: *const u8, len: usize) -> u64 {
    if ptr.is_null() {
        return u64::MAX;
    }
    let Ok(s) = core::str::from_utf8(slice::from_raw_parts(ptr, len)) else {
        return u64::MAX;
    };
    #[cfg(feature = "text")]
    {
        use unicode_width::UnicodeWidthStr;
        s.width() as u64
    }
    #[cfg(not(feature = "text"))]
    {
        s.chars().filter(|c| !c.is_control()).count() as u64
    }
}

#[no_mangle]
pub unsafe extern "system" fn rune_adler32_buf(ptr: *const u8, len: usize) -> u64 {
    if ptr.is_null() {
        return 0;
    }
    let data = slice::from_raw_parts(ptr, len);
    #[cfg(feature = "checksum")]
    {
        adler2::adler32_slice(data) as u64
    }
    #[cfg(not(feature = "checksum"))]
    {
        let _ = data;
        0
    }
}
