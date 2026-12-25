use std::collections::{HashMap, HashSet};

pub fn map_set_vec_v20_test() -> u64 {
    let mut m = HashMap::new();
    m.insert(1, 100);
    let e1 = m.entry(1).or_insert(999);
    let e2 = m.entry(2).or_insert(250);
    let mlen1 = m.len();
    m.clear();
    let mlen2 = m.len();

    let mut s = HashSet::new();
    s.insert(5);
    s.insert(9);
    s.clear();

    let mut v = Vec::new();
    v.push(10);
    v.push(20);
    v.push(30);
    v.push(40);
    let sr = v.swap_remove(1);
    let ns = if v.is_sorted() { 1 } else { 10 };
    v.sort();
    let ys = if v.is_sorted() { 20 } else { 0 };

    e1 + e2 + mlen1 + mlen2 + s.len() + sr + ns + ys
}

pub fn math_v20_test() -> u64 {
    let dc1 = 10u64.div_ceil(3);
    let dc2 = 12u64.div_ceil(3);
    let mp = 10u64.midpoint(20);
    let lg = 64u64.ilog2();
    let m1 = if 24u64.is_multiple_of(6) { 100 } else { 0 };
    let m2 = if 25u64.is_multiple_of(6) { 0 } else { 50 };
    dc1 + dc2 + mp + lg + m1 + m2
}
