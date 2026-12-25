use std::collections::VecDeque;

pub fn deque_append_v27_test() -> u64 {
    let mut dq: VecDeque<u64> = VecDeque::new();
    dq.push_back(10);
    dq.push_back(20);
    dq.push_back(30);
    dq.push_back(40);
    dq.push_back(50);

    let f = dq.swap_remove_front(2).unwrap();
    let b = dq.swap_remove_back(1).unwrap();
    let none_v = dq.swap_remove_back(9).unwrap_or(7);
    let dq_mid = dq.get(1).unwrap();

    let mut v1: Vec<u64> = Vec::new();
    v1.push(1);
    v1.push(2);
    let mut v2: Vec<u64> = Vec::new();
    v2.push(3);
    v2.push(4);
    v2.push(5);
    v1.append(&mut v2);

    f + b + none_v + dq.len() + dq_mid + v1.len() + v1.get(4).unwrap() + v2.len()
}

pub fn strict_math_v27_test() -> u64 {
    let a = (10u64).strict_add(15);
    let b = (50u64).strict_sub(18);
    let c = (6u64).strict_mul(7);
    let m1 = (17u64).checked_next_multiple_of(8).unwrap();
    let m2 = (16u64).checked_next_multiple_of(8).unwrap();
    let m0 = (10u64).checked_next_multiple_of(0).unwrap_or(9);

    a + b + c + m1 + m2 + m0
}
