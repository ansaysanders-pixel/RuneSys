pub fn ordering_ops_demo() -> u64 {
    let o1 = 5u64.cmp(10u64);
    let o2 = 7u64.cmp(7u64);
    let o3 = o2.then(o1.reverse());
    let mut sum = 0u64;
    if o1.is_lt() { sum += 5; }
    if o1.is_le() { sum += 5; }
    if o2.is_eq() { sum += 5; }
    if o3.is_gt() { sum += 5; }
    if o3.is_ne() { sum += 2; }
    sum
}

pub fn wrapping_saturating_demo() -> u64 {
    let w = std::num::Wrapping(12u64).get();
    let s = std::num::Saturating(8u64).get();
    let gt = std::cmp::Ordering::Greater;
    if gt.is_ge() { w + s } else { 0 }
}
