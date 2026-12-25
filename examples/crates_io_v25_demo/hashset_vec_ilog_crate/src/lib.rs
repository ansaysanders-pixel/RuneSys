use std::collections::{BTreeSet, HashSet};

pub fn str_set_v25_test() -> u64 {
    let mut s = String::new();
    s.push_byte(114);
    s.push_byte(117);
    s.push_byte(115);
    s.push_byte(116);

    let mut flags = 0u64;
    if s.contains_byte(115) {
        flags = flags + 10;
    }
    if s.contains_byte(122) {
        flags = flags + 100;
    } else {
        flags = flags + 5;
    }

    let mut bt1: BTreeSet<u64> = BTreeSet::new();
    bt1.insert(1);
    bt1.insert(2);
    bt1.insert(3);
    let mut bt2: BTreeSet<u64> = BTreeSet::new();
    bt2.insert(1);
    bt2.insert(3);
    if bt1.is_superset(&bt2) {
        flags = flags + 20;
    }
    if bt2.is_superset(&bt1) {
        flags = flags + 100;
    } else {
        flags = flags + 7;
    }

    let mut hs1: HashSet<u64> = HashSet::new();
    hs1.insert(10);
    hs1.insert(20);
    hs1.insert(30);
    let mut hs2: HashSet<u64> = HashSet::new();
    hs2.insert(10);
    hs2.insert(30);
    let mut hs3: HashSet<u64> = HashSet::new();
    hs3.insert(40);
    hs3.insert(50);

    if hs2.is_subset(&hs1) {
        flags = flags + 11;
    }
    if hs1.is_superset(&hs2) {
        flags = flags + 13;
    }
    if hs1.is_disjoint(&hs3) {
        flags = flags + 17;
    }
    if hs1.is_disjoint(&hs2) {
        flags = flags + 100;
    } else {
        flags = flags + 3;
    }

    flags
}

pub fn vec_ilog_v25_test() -> u64 {
    let mut v: Vec<u64> = Vec::new();
    v.push(2);
    v.push(5);
    let r = v.repeat(3);
    let rsum = r.len() + r.get(0).unwrap() + r.get(3).unwrap() + r.get(5).unwrap();

    let l1 = (81u64).ilog(3);
    let l2 = (100u64).ilog(3);
    let c1 = (64u64).checked_ilog(4).unwrap();
    let c0 = (0u64).checked_ilog(2).unwrap_or(50);
    let cbad = (10u64).checked_ilog(1).unwrap_or(40);

    let m1 = (16u64).next_multiple_of(8);
    let m2 = (17u64).next_multiple_of(8);
    let m3 = (0u64).next_multiple_of(5);

    rsum + l1 + l2 + c1 + c0 + cbad + m1 + m2 + m3
}
