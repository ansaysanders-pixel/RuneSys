use std::collections::VecDeque;

pub fn str_deque_v26_test() -> u64 {
    let mut s = String::new();
    s.push_byte(65);
    s.push_byte(66);
    s.push_byte(67);
    s.push_byte(68);
    s.push_byte(69);
    let mut tail = s.split_off(2);
    let b0 = tail.byte_at(0);
    tail.truncate(1);

    let mut dq: VecDeque<u64> = VecDeque::new();
    dq.push_back(10);
    dq.push_back(20);
    dq.push_back(30);
    dq.push_back(40);

    let mut flags = 0u64;
    if dq.contains(30) {
        flags = flags + 10;
    }
    if dq.contains(99) {
        flags = flags + 100;
    }
    dq.truncate(2);
    if dq.contains(30) {
        flags = flags + 100;
    } else {
        flags = flags + 5;
    }

    s.len() + tail.len() + b0 + dq.len() + flags
}

pub fn vec_math_v26_test() -> u64 {
    let mut v: Vec<u64> = Vec::new();
    v.push(1);
    v.push(2);
    v.push(3);
    v.push(4);
    v.push(5);

    let tail = v.split_off(3);
    v.truncate(2);
    v.resize(5, 9);

    let vsum = v.len() + v.get(4).unwrap() + tail.len() + tail.get(0).unwrap();

    let d1 = (10u64).div_ceil(3);
    let d2 = (12u64).div_ceil(3);
    let m1 = (10u64).midpoint(20);
    let m2 = (11u64).midpoint(20);

    let mut mf = 0u64;
    if (18u64).is_multiple_of(6) {
        mf = mf + 7;
    }
    if (19u64).is_multiple_of(6) {
        mf = mf + 100;
    } else {
        mf = mf + 3;
    }
    if (0u64).is_multiple_of(0) {
        mf = mf + 11;
    }

    vsum + d1 + d2 + m1 + m2 + mf
}
