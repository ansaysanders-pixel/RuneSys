pub fn bit_isolate_demo(x: u64) -> u64 {
    let lo = x.isolate_lowest_one();
    let hi = x.isolate_highest_one();
    let bw = x.bit_width();
    let dj = lo.unchecked_disjoint_bitor(hi);
    lo + hi + bw + dj
}

pub fn wrapping_shift_demo(a: u64) -> u64 {
    let s1 = a.wrapping_shl(66);
    let s2 = (48u64).wrapping_shr(66);
    let z0 = (0u64).isolate_highest_one();
    s1 + s2 + z0
}
