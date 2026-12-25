use std::collections::VecDeque;

pub fn vecdeque_ring_test() -> u64 {
    let mut d = VecDeque::new();
    d.push_back(10);
    d.push_back(20);
    d.push_front(5);
    d.push_front(1);
    let f = d.pop_front().unwrap();
    let b = d.pop_back().unwrap();
    let g0 = d.get(0).unwrap();
    let g1 = d.get(1).unwrap();
    let ln = d.len();
    f * 100 + b * 10 + g0 + g1 + ln
}

pub fn string_mem_ops_test() -> u64 {
    let mut s = String::new();
    s.push(32);
    s.push(114);
    s.push(117);
    s.push(110);
    s.push(101);
    s.push(32);
    let t = s.trim();
    let mut pfx = String::new();
    pfx.push(114);
    pfx.push(117);
    let mut sfx = String::new();
    sfx.push(110);
    sfx.push(101);
    let sw = if t.starts_with(&pfx) { 10 } else { 0 };
    let ew = if t.ends_with(&sfx) { 20 } else { 0 };
    let mut a: u64 = 7;
    let mut b: u64 = 13;
    std::mem::swap(&mut a, &mut b);
    let old = std::mem::replace(&mut a, 50);
    let tk = std::mem::take(&mut b);
    t.len() + sw + ew + a + old + tk + b
}
