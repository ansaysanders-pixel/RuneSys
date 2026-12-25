pub fn hashset_ops_test() -> u64 {
    let mut s = HashSet::new();
    let a: u64 = if s.insert(10) { 1 } else { 0 };
    let b: u64 = if s.insert(20) { 1 } else { 0 };
    let dup: u64 = if s.insert(10) { 1 } else { 0 };
    let has20: u64 = if s.contains(20) { 1 } else { 0 };
    let rem10: u64 = if s.remove(10) { 1 } else { 0 };
    let has10: u64 = if s.contains(10) { 1 } else { 0 };
    a + b * 2 + dup * 4 + has20 * 8 + rem10 * 16 + has10 * 32 + s.len() * 100
}

pub fn vec_dedup_bsearch_test() -> u64 {
    let mut v = [30, 10, 20, 10, 30, 20];
    v.sort();
    v.dedup();
    let idx: u64 = v.binary_search(20).unwrap_or(99);
    let miss: u64 = if v.binary_search(25).is_err() { 1 } else { 0 };
    v.len() * 100 + idx * 10 + miss
}
