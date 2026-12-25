use std::collections::{BTreeMap, BinaryHeap};

pub fn btreemap_ops_test() -> u64 {
    let mut m = BTreeMap::new();
    m.insert(30, 300);
    m.insert(10, 100);
    m.insert(20, 200);
    m.insert(10, 150);
    let g10 = m.get(10).unwrap();
    let g20 = m.get(20).unwrap();
    let has30 = if m.contains_key(30) { 1 } else { 0 };
    let rem = m.remove(20).unwrap();
    let ln = m.len();
    g10 + g20 + rem + has30 + ln
}

pub fn binary_heap_ops_test() -> u64 {
    let mut h = BinaryHeap::new();
    h.push(15);
    h.push(42);
    h.push(7);
    h.push(99);
    let pk = h.peek().unwrap();
    let p1 = h.pop().unwrap();
    let p2 = h.pop().unwrap();
    let p3 = h.pop().unwrap();
    let ln = h.len();
    pk + p1 + p2 + p3 + ln
}
