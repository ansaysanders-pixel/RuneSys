#[no_mangle]
pub unsafe extern "system" fn rs_json_array_sum(ptr: *const u8, len: u64) -> u64 {
    if ptr.is_null() || len == 0 || len > 16 * 1024 * 1024 {
        return 0;
    }
    let bytes = std::slice::from_raw_parts(ptr, len as usize);
    let vals: Vec<u64> = match serde_json::from_slice(bytes) {
        Ok(v) => v,
        Err(_) => return 0,
    };
    vals.into_iter().fold(0u64, |acc, x| acc.wrapping_add(x))
}

#[no_mangle]
pub extern "system" fn rs_sum5(a: u64, b: u64, c: u64, d: u64, e: u64) -> u64 {
    a.wrapping_add(b)
        .wrapping_add(c)
        .wrapping_add(d)
        .wrapping_add(e)
}
