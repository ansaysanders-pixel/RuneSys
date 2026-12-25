use std::collections::VecDeque;

pub fn test_string_cap(extra: u64) -> u64 {
    let mut s = String::new();
    s.push(65);
    s.push(66);
    s.push(67);
    s.reserve(extra);
    let c1 = s.capacity();
    s.shrink_to(10);
    let c2 = s.capacity();
    s.shrink_to_fit();
    let c3 = s.capacity();
    s.reserve_exact(5);
    let c4 = s.capacity();
    let b0 = s.byte_at(0);
    let b2 = s.byte_at(2);
    c1 + c2 + c3 + c4 + b0 + b2
}

pub fn test_deque_cap(extra: u64) -> u64 {
    let mut d: VecDeque<u64> = VecDeque::new();
    d.push_back(10);
    d.push_back(20);
    d.push_front(5);
    d.reserve(extra);
    let c1 = d.capacity();
    d.shrink_to(10);
    let c2 = d.capacity();
    d.shrink_to_fit();
    let c3 = d.capacity();
    let f = d.front().unwrap_or(0);
    let b = d.back().unwrap_or(0);
    c1 + c2 + c3 + f + b
}
