use std::collections::{BTreeMap, HashMap};

pub fn test_btreemap_kv_entry() -> u64 {
    let mut m: BTreeMap<u64, u64> = BTreeMap::new();
    m.insert(10, 100);
    m.insert(20, 200);
    let (k1, v1) = m.get_key_value(&10).unwrap();
    let miss = if m.get_key_value(&99).is_none() { 1 } else { 0 };
    let (k2, v2) = m.remove_entry(&20).unwrap();
    let miss2 = if m.remove_entry(&20).is_none() { 1 } else { 0 };
    // k1=10, v1=100, miss=1, k2=20, v2=200, miss2=1, len=1 -> 10+100+1+20+200+1+1 = 333
    k1 + v1 + miss + k2 + v2 + miss2 + m.len()
}

pub fn test_hashmap_kv_entry() -> u64 {
    let mut m: HashMap<u64, u64> = HashMap::new();
    m.insert(3, 30);
    m.insert(7, 70);
    let (k1, v1) = m.get_key_value(&3).unwrap();
    let miss = if m.get_key_value(&99).is_none() { 1 } else { 0 };
    let (k2, v2) = m.remove_entry(&7).unwrap();
    let miss2 = if m.remove_entry(&7).is_none() { 1 } else { 0 };
    // k1=3, v1=30, miss=1, k2=7, v2=70, miss2=1, len=1 -> 3+30+1+7+70+1+1 = 113
    k1 + v1 + miss + k2 + v2 + miss2 + m.len()
}
