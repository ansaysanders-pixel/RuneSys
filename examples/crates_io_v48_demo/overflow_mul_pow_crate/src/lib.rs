pub fn overflow_mul_div_demo(a: u64, b: u64) -> u64 {
    let m1 = a.overflowing_mul(b);
    let d1 = a.overflowing_div(b);
    let r1 = a.overflowing_rem(b);
    let d2 = a.overflowing_div_euclid(b);
    let r2 = a.overflowing_rem_euclid(b);
    m1.0 + d1.0 + r1.0 + d2.0 + r2.0
}

pub fn overflow_pow_demo(base: u64, exp: u64) -> u64 {
    let p1 = base.overflowing_pow(exp);
    let p2 = base.overflowing_pow(64);
    p1.0 + p1.1 + p2.1
}
