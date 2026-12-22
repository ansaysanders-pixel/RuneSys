//! Trusted Rust cdylib bridge demonstrating real crates.io libraries
//! (`serde` + derive, `serde_json`, `rayon`, `regex`) called from RuneSys
//! over Win64 C/system ABI with opaque handles compatible with RuneSys `drop_impl`.

use rayon::prelude::*;
use regex::Regex;
use serde::{Deserialize, Serialize};
use serde_json::Value;

#[derive(Deserialize)]
struct ScoreInput {
    name: String,
    base: u64,
    bonus: u64,
}

#[derive(Serialize)]
struct ScoreOutput {
    name: String,
    total: u64,
}

unsafe fn bytes_from_raw<'a>(ptr: *const u8, len: u64) -> Option<&'a [u8]> {
    if ptr.is_null() || len > 16 * 1024 * 1024 {
        return None;
    }
    Some(std::slice::from_raw_parts(ptr, len as usize))
}

/// Parse UTF-8 JSON into a heap-allocated `serde_json::Value` and return an opaque handle.
/// Returns 0 on invalid JSON. Caller must release via `rune_json_free_handle` (or `drop_impl`).
#[no_mangle]
pub unsafe extern "system" fn rune_json_parse_handle(ptr: *const u8, len: u64) -> u64 {
    let bytes = match bytes_from_raw(ptr, len) {
        Some(b) => b,
        None => return 0,
    };
    match serde_json::from_slice::<Value>(bytes) {
        Ok(val) => Box::into_raw(Box::new(val)) as u64,
        Err(_) => 0,
    }
}

/// Extract a u64 top-level field from an opaque `serde_json::Value` handle.
#[no_mangle]
pub unsafe extern "system" fn rune_json_get_u64(
    handle: u64,
    key_ptr: *const u8,
    key_len: u64,
) -> u64 {
    if handle == 0 {
        return 0;
    }
    let key_bytes = match bytes_from_raw(key_ptr, key_len) {
        Some(b) => b,
        None => return 0,
    };
    let key = match std::str::from_utf8(key_bytes) {
        Ok(s) => s,
        Err(_) => return 0,
    };
    let val = &*(handle as *const Value);
    val.get(key).and_then(|v| v.as_u64()).unwrap_or(0)
}

/// Free an opaque `serde_json::Value` handle (designed to be invoked by RuneSys `drop_impl`).
#[no_mangle]
pub unsafe extern "system" fn rune_json_free_handle(handle: u64) -> u64 {
    if handle != 0 {
        drop(Box::from_raw(handle as *mut Value));
        1
    } else {
        0
    }
}

/// Deserialize `ScoreInput` via `#[derive(Deserialize)]`, compute `base + bonus`,
/// and serialize `ScoreOutput` JSON into `out_ptr[0..out_cap)`. Returns written byte count.
#[no_mangle]
pub unsafe extern "system" fn rune_serde_sum_and_encode(
    in_ptr: *const u8,
    in_len: u64,
    out_ptr: *mut u8,
    out_cap: u64,
) -> u64 {
    if out_ptr.is_null() {
        return 0;
    }
    let in_bytes = match bytes_from_raw(in_ptr, in_len) {
        Some(b) => b,
        None => return 0,
    };
    let parsed: ScoreInput = match serde_json::from_slice(in_bytes) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    let out = ScoreOutput {
        name: parsed.name,
        total: parsed.base.wrapping_add(parsed.bonus),
    };
    let encoded = match serde_json::to_vec(&out) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    if (encoded.len() as u64) > out_cap {
        return 0;
    }
    std::ptr::copy_nonoverlapping(encoded.as_ptr(), out_ptr, encoded.len());
    encoded.len() as u64
}

/// Compute parallel sum of squares over a RuneSys `u64` buffer using Rayon's work-stealing pool.
#[no_mangle]
pub unsafe extern "system" fn rune_rayon_par_sum_sq(ptr: *const u64, count: u64) -> u64 {
    if ptr.is_null() || count == 0 || count > 16 * 1024 * 1024 {
        return 0;
    }
    let slice = std::slice::from_raw_parts(ptr, count as usize);
    slice
        .par_iter()
        .map(|&x| x.wrapping_mul(x))
        .reduce(|| 0u64, |a, b| a.wrapping_add(b))
}

/// Compile a Rust `regex::Regex` and count non-overlapping matches in `text`.
#[no_mangle]
pub unsafe extern "system" fn rune_regex_count_matches(
    pat_ptr: *const u8,
    pat_len: u64,
    text_ptr: *const u8,
    text_len: u64,
) -> u64 {
    let pb = match bytes_from_raw(pat_ptr, pat_len) {
        Some(b) => b,
        None => return 0,
    };
    let tb = match bytes_from_raw(text_ptr, text_len) {
        Some(b) => b,
        None => return 0,
    };
    let pat = match std::str::from_utf8(pb) {
        Ok(s) => s,
        Err(_) => return 0,
    };
    let text = match std::str::from_utf8(tb) {
        Ok(s) => s,
        Err(_) => return 0,
    };
    match Regex::new(pat) {
        Ok(re) => re.find_iter(text).count() as u64,
        Err(_) => 0,
    }
}
