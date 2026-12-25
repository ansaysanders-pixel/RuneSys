use std::collections::{BinaryHeap, HashMap, HashSet};

pub fn test_heap_into_vecs(x: u64) -> u64 {
    let mut h: BinaryHeap<u64> = BinaryHeap::new();
    h.push(30);
    h.push(x);
    h.push(20);
    let sv = h.into_sorted_vec();
    let a0 = sv.get(0).unwrap_or(0);
    let a1 = sv.get(1).unwrap_or(0);
    let a2 = sv.get(2).unwrap_or(0);

    let mut h2: BinaryHeap<u64> = BinaryHeap::new();
    h2.push(5);
    h2.push(15);
    let v2 = h2.into_vec();
    let r0 = v2.get(0).unwrap_or(0);
    a0 + a1 + a2 + v2.len() + r0
}

pub fn test_hash_reserve(extra: u64) -> u64 {
    let mut hs: HashSet<u64> = HashSet::new();
    hs.insert(11);
    hs.insert(22);
    hs.reserve(extra);
    let c1 = hs.capacity();
    let ok1 = if hs.contains(11) && hs.contains(22) { 10 } else { 0 };

    let mut hm: HashMap<u64, u64> = HashMap::new();
    hm.insert(7, 40);
    hm.reserve(extra);
    let c2 = hm.capacity();
    let v = hm.get(7).unwrap_or(0);
    c1 + c2 + ok1 + v
}
