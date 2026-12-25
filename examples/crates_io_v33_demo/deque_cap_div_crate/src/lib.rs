use std::collections::VecDeque;

pub fn deque_cap_v33_test() -> u64 {
    let mut d: VecDeque<u64> = VecDeque::new();
    d.push_back(11);
    d.push_back(22);
    d.capacity() + d.len()
}

pub fn div_euclid_v33_test() -> u64 {
    let a: u64 = 100;
    let wd = a.wrapping_div(6);
    let wr = a.wrapping_rem(6);
    let wde = a.wrapping_div_euclid(7);
    let wre = a.wrapping_rem_euclid(7);
    let cde1 = a.checked_div_euclid(5).unwrap_or(0);
    let cde0 = a.checked_div_euclid(0).unwrap_or(9);
    let cre1 = a.checked_rem_euclid(9).unwrap_or(0);
    let cre0 = a.checked_rem_euclid(0).unwrap_or(7);
    wd + wr + wde + wre + cde1 + cde0 + cre1 + cre0
}
