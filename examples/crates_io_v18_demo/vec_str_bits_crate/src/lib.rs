pub fn vec_str_mut_test() -> u64 {
    let mut v = Vec::new();
    v.push(10);
    v.push(20);
    v.push(30);
    v.truncate(2);
    v.resize(4, 7);
    let mut w = Vec::new();
    w.push(5);
    w.push(6);
    v.extend_from_slice(&w);

    let mut s = String::from("hello!");
    s.truncate(5);
    let ascii_bonus = if s.is_ascii() { 100 } else { 0 };
    let l1 = s.len();
    s.clear();
    let l2 = s.len();

    let last = v.get(5).unwrap_or(0);
    v.len() * 10 + ascii_bonus + l1 + l2 + last
}

pub fn bits_cmp_test() -> u64 {
    let x: u64 = 1;
    let rl = x.rotate_left(4);
    let rr = rl.rotate_right(2);
    let np = 19u64.next_power_of_two();
    let rb = x.reverse_bits();
    let rb1 = rb.rotate_left(1);
    let mn = std::cmp::min(100, 42);
    let mx = std::cmp::max(10, 55);
    rl + rr + np + rb1 + mn + mx
}
