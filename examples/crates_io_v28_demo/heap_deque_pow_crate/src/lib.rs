use std::collections::{BinaryHeap, VecDeque};

pub fn deque_heap_append_v28_test() -> u64 {
    let mut d1: VecDeque<u64> = VecDeque::new();
    d1.push_back(10);
    d1.push_back(20);
    let mut d2: VecDeque<u64> = VecDeque::new();
    d2.push_back(30);
    d2.push_back(40);
    d2.push_back(50);
    d1.append(&mut d2);
    let dsum = d1.len() + d2.len() + d1.get(3).unwrap();

    let mut h1: BinaryHeap<u64> = BinaryHeap::new();
    h1.push(5);
    h1.push(15);
    let mut h2: BinaryHeap<u64> = BinaryHeap::new();
    h2.push(40);
    h2.push(25);
    h2.push(10);
    h1.append(&mut h2);
    let hlen = h1.len();
    let h2len = h2.len();
    let top1 = h1.pop().unwrap();
    let top2 = h1.pop().unwrap();

    dsum + hlen + h2len + top1 + top2
}

pub fn strict_pow_v28_test() -> u64 {
    let d = (100u64).strict_div(7);
    let r = (100u64).strict_rem(7);
    let p = (3u64).strict_pow(4);
    let n1 = (17u64).checked_next_power_of_two().unwrap();
    let n2 = (16u64).checked_next_power_of_two().unwrap();
    let n0 = (0u64).checked_next_power_of_two().unwrap();

    d + r + p + n1 + n2 + n0
}
