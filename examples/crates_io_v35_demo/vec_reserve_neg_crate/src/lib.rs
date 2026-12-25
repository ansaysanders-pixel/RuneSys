pub fn test_vec_reserve(extra: u64) -> u64 {
    let mut v: Vec<u64> = Vec::new();
    v.push(10);
    v.push(20);
    v.push(30);
    v.reserve(extra);
    let c1 = v.capacity();
    v.shrink_to(12);
    let c2 = v.capacity();
    v.shrink_to_fit();
    let c3 = v.capacity();
    v.reserve_exact(7);
    let c4 = v.capacity();
    let e0 = v.get(0).unwrap_or(0);
    let e2 = v.get(2).unwrap_or(0);
    c1 + c2 + c3 + c4 + v.len() + e0 + e2
}

pub fn test_strict_neg(x: u64) -> u64 {
    let z: u64 = 0;
    let sn = z.strict_neg();
    let ok = if sn == 0 { 50 } else { 0 };
    ok + x
}
