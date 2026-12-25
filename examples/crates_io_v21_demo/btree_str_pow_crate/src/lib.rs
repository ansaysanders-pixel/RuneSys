use std::collections::{BTreeMap, BinaryHeap};

pub fn btree_heap_str_v21_test() -> u64 {
    let mut bm = BTreeMap::new();
    bm.insert(30, 300);
    bm.insert(10, 100);
    bm.insert(20, 200);
    let fk = bm.first_key().unwrap_or(0);
    let lk = bm.last_key().unwrap_or(0);
    bm.clear();

    let mut h = BinaryHeap::new();
    h.push(5);
    h.push(9);
    h.clear();

    let s = String::from("abca");
    let f1 = s.find_byte(97).unwrap_or(99);
    let r1 = s.rfind_byte(97).unwrap_or(99);
    let f2 = s.find_byte(122).unwrap_or(50);
    let rep = s.repeat(3);

    fk + lk + bm.len() + h.len() + f1 + r1 + f2 + rep.len()
}

pub fn pow_isqrt_v21_test() -> u64 {
    let sq1 = 144u64.isqrt();
    let sq2 = 150u64.isqrt();
    let wp = 3u64.wrapping_pow(4);
    let cp1 = 2u64.checked_pow(10).unwrap_or(0);
    let cp2 = 10u64.checked_pow(30).unwrap_or(7);
    sq1 + sq2 + wp + cp1 + cp2
}
