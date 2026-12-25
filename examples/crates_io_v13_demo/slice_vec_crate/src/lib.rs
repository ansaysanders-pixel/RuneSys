pub fn slice_query_test(data: &[u8], pfx: &[u8], sfx: &[u8]) -> u64 {
    let f: u64 = data.first().unwrap_or(0);
    let l: u64 = data.last().unwrap_or(0);
    let g: u64 = data.get(2).unwrap_or(0);
    let sw: u64 = if data.starts_with(pfx) { 1 } else { 0 };
    let ew: u64 = if data.ends_with(sfx) { 1 } else { 0 };
    let has_e: u64 = if data.contains(101) { 1 } else { 0 };
    f + l + g + sw * 10 + ew * 100 + has_e * 1000
}

pub fn vec_swap_clear_test() -> u64 {
    let mut v = [10, 20, 30, 40];
    v.swap(0, 3);
    let f: u64 = v.first().unwrap_or(0);
    let l: u64 = v.last().unwrap_or(0);
    v.clear();
    let e: u64 = if v.is_empty() { 1 } else { 0 };
    f + l + e
}
