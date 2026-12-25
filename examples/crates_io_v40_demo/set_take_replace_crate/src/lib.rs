use std::collections::{BTreeSet, HashSet};

pub fn test_hashset_take_replace(x: u64) -> u64 {
    let mut hs: HashSet<u64> = HashSet::new();
    hs.insert(10);
    hs.insert(x);
    let r1 = hs.replace(25).unwrap_or(0);
    let r2 = hs.replace(40).unwrap_or(99);
    let t1 = hs.take(10).unwrap_or(0);
    let t2 = hs.take(10).unwrap_or(77);
    r1 + r2 + t1 + t2 + hs.len()
}

pub fn test_btreeset_take_replace(x: u64) -> u64 {
    let mut bs: BTreeSet<u64> = BTreeSet::new();
    bs.insert(5);
    bs.insert(x);
    let r1 = bs.replace(15).unwrap_or(0);
    let r2 = bs.replace(30).unwrap_or(88);
    let t1 = bs.take(5).unwrap_or(0);
    let t2 = bs.take(5).unwrap_or(66);
    r1 + r2 + t1 + t2 + bs.len()
}
