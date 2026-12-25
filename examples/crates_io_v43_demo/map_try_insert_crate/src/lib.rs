use std::collections::{BTreeMap, HashMap};

pub fn test_btreemap_try_insert() -> u64 {
    let mut m: BTreeMap<u64, u64> = BTreeMap::new();
    let r1 = m.try_insert(10, 100);
    let ok1 = if r1.is_ok() { r1.unwrap() } else { 0 };
    let r2 = m.try_insert(10, 999);
    let err2 = if r2.is_err() { r2.unwrap_err() } else { 0 };
    let kept = m.get(&10).unwrap_or_default();
    let miss = m.get(&77).unwrap_or_default();
    // ok1=100, err2=100, kept=100, miss=0, len=1 -> 301
    ok1 + err2 + kept + miss + m.len()
}

pub fn test_hashmap_try_insert() -> u64 {
    let mut m: HashMap<u64, u64> = HashMap::new();
    let r1 = m.try_insert(5, 50);
    let ok1 = if r1.is_ok() { r1.unwrap() } else { 0 };
    let r2 = m.try_insert(5, 888);
    let err2 = if r2.is_err() { r2.unwrap_err() } else { 0 };
    let kept = m.get(&5).unwrap_or_default();
    let miss = m.get(&88).unwrap_or_default();
    // ok1=50, err2=50, kept=50, miss=0, len=1 -> 151
    ok1 + err2 + kept + miss + m.len()
}
