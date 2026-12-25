pub fn widening_carrying_demo(a: u64, b: u64) -> u64 {
    let w = a.widening_mul(b);
    let c = (10u64).carrying_mul(5, 7);
    let ca = (10u64).carrying_mul_add(5, 7, 3);
    w.0 + w.1 + c.0 + ca.0
}

pub fn checked_shift_demo(x: u64) -> u64 {
    let a = x.checked_shl(2).unwrap_or(0);
    let b = x.checked_shl(64).unwrap_or(5);
    let c = x.checked_shr(1).unwrap_or(0);
    let d = x.checked_shr(100).unwrap_or(9);
    a + b + c + d
}
