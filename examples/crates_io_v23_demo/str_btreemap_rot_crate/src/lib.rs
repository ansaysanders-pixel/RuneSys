use std::collections::BTreeMap;

pub fn str_btreemap_v23_test() -> u64 {
    let mut s = String::new();
    s.push_byte(65);
    s.push_byte(66);
    s.push_byte(67);
    s.push_byte(68);
    let mut flags = 0u64;
    if s.starts_with_byte(65) {
        flags = flags + 1;
    }
    if s.ends_with_byte(68) {
        flags = flags + 1;
    }
    let popped = s.pop().unwrap();
    let removed = s.remove(1);
    let slen = s.len();

    let mut m: BTreeMap<u64, u64> = BTreeMap::new();
    m.insert(30, 3);
    m.insert(10, 1);
    m.insert(20, 2);
    let k1 = m.pop_first().unwrap();
    let k2 = m.pop_last().unwrap();
    let mlen = m.len();

    flags + popped + removed + slen + k1 + k2 + mlen
}

pub fn vec_rot_ones_v23_test() -> u64 {
    let mut v: Vec<u64> = Vec::new();
    v.push(10);
    v.push(20);
    v.push(30);
    v.push(40);
    v.push(50);
    v.rotate_left(2);
    v.rotate_right(1);
    let a = v.get(0).unwrap();
    let b = v.get(4).unwrap();

    let t1 = (31u64).trailing_ones();
    let l1 = (0xf000_0000_0000_0000u64).leading_ones();
    let c1 = (64u64).checked_ilog2().unwrap();
    let c0 = (0u64).checked_ilog2().unwrap_or(99);

    a + b + t1 + l1 + c1 + c0
}
