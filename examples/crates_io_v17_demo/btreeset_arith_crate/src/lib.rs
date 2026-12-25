use std::collections::BTreeSet;

pub fn btreeset_ops_test() -> u64 {
    let mut s = BTreeSet::new();
    s.insert(40);
    s.insert(10);
    s.insert(25);
    let dup = if s.insert(10) { 1 } else { 0 };
    let f = s.first().unwrap();
    let l = s.last().unwrap();
    let r = if s.remove(25) { 100 } else { 0 };
    let ln = s.len();
    f + l + r + ln + dup
}

pub fn checked_arith_test() -> u64 {
    let a: u64 = 100;
    let ca = a.checked_add(50).unwrap();
    let cs = a.checked_sub(200).unwrap_or(7);
    let cd = a.checked_div(0).unwrap_or(9);
    let cd2 = a.checked_div(4).unwrap();
    let ss = a.saturating_sub(250);
    let wa = a.wrapping_add(11);
    ca + cs + cd + cd2 + ss + wa
}
