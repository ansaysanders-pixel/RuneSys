use std::collections::{HashMap, HashSet};

pub fn test_hashset_shrink(extra: u64) -> u64 {
    let mut hs: HashSet<u64> = HashSet::new();
    hs.insert(101);
    hs.insert(202);
    hs.reserve(extra);
    let c1 = hs.capacity();
    hs.shrink_to(30);
    let c2 = hs.capacity();
    hs.shrink_to_fit();
    let c3 = hs.capacity();
    let ok = if hs.contains(101) && hs.contains(202) { 10 } else { 0 };
    c1 + c2 + c3 + ok
}

pub fn test_hashmap_shrink(extra: u64) -> u64 {
    let mut hm: HashMap<u64, u64> = HashMap::new();
    hm.insert(9, 55);
    hm.reserve(extra);
    let c1 = hm.capacity();
    hm.shrink_to(20);
    let c2 = hm.capacity();
    hm.shrink_to_fit();
    let c3 = hm.capacity();
    let v = hm.get(9).unwrap_or(0);
    c1 + c2 + c3 + v
}
