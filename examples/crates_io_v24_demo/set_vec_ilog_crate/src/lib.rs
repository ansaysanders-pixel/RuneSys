use std::collections::BTreeSet;

pub fn str_set_v24_test() -> u64 {
    let mut s = String::new();
    s.push_byte(32);
    s.push_byte(65);
    s.push_byte(67);
    s.push_byte(32);
    s.insert_byte(2, 66);
    let slen = s.len();
    let tlen = s.trim_ascii_len();
    let mid = s.byte_at(2);

    let mut a: BTreeSet<u64> = BTreeSet::new();
    a.insert(10);
    a.insert(20);
    let mut b: BTreeSet<u64> = BTreeSet::new();
    b.insert(10);
    b.insert(20);
    b.insert(30);
    let mut c: BTreeSet<u64> = BTreeSet::new();
    c.insert(40);
    c.insert(50);

    let mut flags = 0u64;
    if a.is_subset(&b) {
        flags = flags + 1;
    }
    if a.is_disjoint(&c) {
        flags = flags + 1;
    }
    if b.is_disjoint(&a) {
        flags = flags + 100;
    }

    slen + tlen + mid + flags
}

pub fn vec_ilog_v24_test() -> u64 {
    let mut v: Vec<u64> = Vec::new();
    v.push(1);
    v.push(2);
    v.push(3);
    v.push(4);
    let mut pre: Vec<u64> = Vec::new();
    pre.push(1);
    pre.push(2);
    let mut suf: Vec<u64> = Vec::new();
    suf.push(3);
    suf.push(4);

    let mut flags = 0u64;
    if v.starts_with(&pre) {
        flags = flags + 1;
    }
    if v.ends_with(&suf) {
        flags = flags + 1;
    }
    v.fill(9);
    let fsum = v.get(0).unwrap() + v.get(3).unwrap();

    let l1 = (1000u64).ilog10();
    let l2 = (99999u64).checked_ilog10().unwrap();
    let l0 = (0u64).checked_ilog10().unwrap_or(50);
    let sp = (3u64).saturating_pow(4);

    flags + fsum + l1 + l2 + l0 + sp
}
