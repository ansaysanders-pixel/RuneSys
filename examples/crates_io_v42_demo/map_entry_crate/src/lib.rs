use std::collections::{BTreeMap, HashMap};

pub fn test_btreemap_entry() -> u64 {
    let mut m: BTreeMap<u64, u64> = BTreeMap::new();
    let v1 = m.entry(10).or_insert(100);
    let v2 = m.entry(10).or_insert(999);
    let v3 = m.entry(20).or_default();
    let k1 = m.entry(30).key();
    // v1=100, v2=100, v3=0, k1=30, len=2 -> 232
    v1 + v2 + v3 + k1 + m.len()
}

pub fn test_hashmap_entry() -> u64 {
    let mut m: HashMap<u64, u64> = HashMap::new();
    let v1 = m.entry(5).or_insert(50);
    let v2 = m.entry(5).or_default();
    let v3 = m.entry(9).or_default();
    let k1 = m.entry(12).key();
    // v1=50, v2=50, v3=0, k1=12, len=2 -> 114
    v1 + v2 + v3 + k1 + m.len()
}
