use std::collections::{BTreeSet, VecDeque};

pub fn deque_btreeset_v22_test() -> u64 {
    let mut dq: VecDeque<u64> = VecDeque::new();
    dq.push_back(10);
    dq.push_back(20);
    dq.push_back(30);
    dq.push_back(40);
    dq.rotate_left(1);
    dq.swap(0, 2);
    dq.rotate_right(1);
    let f = dq.front().unwrap();
    let b = dq.back().unwrap();

    let mut set: BTreeSet<u64> = BTreeSet::new();
    set.insert(50);
    set.insert(10);
    set.insert(30);
    let p1 = set.pop_first().unwrap();
    let p2 = set.pop_last().unwrap();
    let rem_len = set.len();
    set.clear();
    let final_len = set.len();

    f + b + p1 + p2 + rem_len + final_len
}

pub fn vec_dedup_bits_v22_test() -> u64 {
    let mut v: Vec<u64> = Vec::new();
    v.push(5);
    v.push(5);
    v.push(8);
    v.push(8);
    v.push(8);
    v.push(3);
    v.dedup();
    let dlen = v.len();
    v.swap(0, 2);
    let a = v.get(0).unwrap();
    let c = v.get(2).unwrap();

    let x: u64 = 0x0102_0304_0506_0708;
    let sw = x.swap_bytes();
    let low = sw & 0xff;
    let rt = sw.to_be();
    let le = x.to_le();
    let mut eq_ok = 0;
    if rt == le {
        eq_ok = 1;
    }
    let zc = (15u64).count_zeros();

    dlen + a + c + low + zc - 1 + eq_ok
}
