use std::collections::{BinaryHeap, VecDeque};

pub fn deque_heap_v31_test() -> u64 {
    let mut d: VecDeque<u64> = VecDeque::new();
    d.push_back(10);
    d.push_back(20);
    d.push_back(30);
    d.push_back(40);
    d.push_back(50);
    let d2 = d.split_off(2);

    let mut h: BinaryHeap<u64> = BinaryHeap::new();
    h.push(7);

    let mut score: u64 = d.len() * 10 + d2.len();
    score += d.back().unwrap_or(0);
    score += d2.front().unwrap_or(0);
    if h.capacity() >= 64 { score += 10; }
    score
}

pub fn ascii_ext_v31_test() -> u64 {
    let mut score: u64 = 0;
    let lo: u64 = 109;
    if lo.is_ascii_lowercase() { score += 10; }
    if lo.is_ascii_graphic() { score += 10; }
    if lo.eq_ignore_ascii_case(77) { score += 10; }

    let up: u64 = 81;
    if up.is_ascii_uppercase() { score += 10; }
    if up.eq_ignore_ascii_case(113) { score += 10; }

    let ctl: u64 = 27;
    if ctl.is_ascii_control() { score += 10; }
    if ctl.is_ascii_graphic() { score += 1; }

    let del: u64 = 127;
    if del.is_ascii_control() { score += 10; }

    let p1: u64 = 33;
    if p1.is_ascii_punctuation() { score += 10; }
    let p2: u64 = 64;
    if p2.is_ascii_punctuation() { score += 5; }
    let p3: u64 = 95;
    if p3.is_ascii_punctuation() { score += 5; }
    let p4: u64 = 126;
    if p4.is_ascii_punctuation() { score += 5; }
    score
}
