use std::collections::{BinaryHeap, VecDeque};

pub fn test_heap_cap(extra: u64) -> u64 {
    let mut h: BinaryHeap<u64> = BinaryHeap::new();
    h.push(15);
    h.push(40);
    h.push(25);
    h.reserve(extra);
    let c1 = h.capacity();
    h.shrink_to(20);
    let c2 = h.capacity();
    h.shrink_to_fit();
    let c3 = h.capacity();
    h.reserve_exact(9);
    let c4 = h.capacity();
    let top = h.peek().unwrap_or(0);
    c1 + c2 + c3 + c4 + top
}

pub fn test_deque_contig(x: u64) -> u64 {
    let mut d: VecDeque<u64> = VecDeque::new();
    d.push_back(20);
    d.push_back(30);
    d.push_front(x);
    let sl = d.make_contiguous();
    let s_len = sl.len();
    let s0 = sl.get(0).unwrap_or(0);
    let s2 = sl.get(2).unwrap_or(0);
    let f = d.front().unwrap_or(0);
    s_len + s0 + s2 + f
}
