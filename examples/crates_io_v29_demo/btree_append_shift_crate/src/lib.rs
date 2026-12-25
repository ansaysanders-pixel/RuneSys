use std::collections::{BTreeMap, BTreeSet};

pub fn btree_append_v29_test() -> u64 {
    let mut m1: BTreeMap<u64, u64> = BTreeMap::new();
    m1.insert(1, 10);
    m1.insert(3, 30);
    let mut m2: BTreeMap<u64, u64> = BTreeMap::new();
    m2.insert(2, 20);
    m2.insert(3, 33);
    m2.insert(4, 40);
    m1.append(&mut m2);
    let msum = m1.len() + m2.len() + m1.get(2).unwrap() + m1.get(3).unwrap();

    let mut s1: BTreeSet<u64> = BTreeSet::new();
    s1.insert(5);
    s1.insert(15);
    let mut s2: BTreeSet<u64> = BTreeSet::new();
    s2.insert(10);
    s2.insert(15);
    s2.insert(20);
    s1.append(&mut s2);
    let ssum = s1.len() + s2.len() + s1.first().unwrap() + s1.last().unwrap();

    msum + ssum
}

pub fn shift_v29_test() -> u64 {
    let a = (3u64).strict_shl(4);
    let b = (128u64).strict_shr(3);
    let c = (5u64).unbounded_shl(2);
    let d = (5u64).unbounded_shl(64);
    let e = (80u64).unbounded_shr(3);
    let f = (80u64).unbounded_shr(100);

    a + b + c + d + e + f
}
