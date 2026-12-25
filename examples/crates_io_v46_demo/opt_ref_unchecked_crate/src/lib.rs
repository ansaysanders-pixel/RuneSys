pub fn opt_ref_flatten_demo(x: u64) -> u64 {
    let a = Some(x).as_ref().copied().unwrap();
    let b = Some(x + 2).as_mut().cloned().unwrap();
    let c = Some(Some(x + 5)).flatten().unwrap();
    let d = Some(None).flatten().unwrap_or(3);
    a + b + c + d
}

pub fn unchecked_arith_demo(a: u64, b: u64) -> u64 {
    let s1 = a.unchecked_add(b);
    let s2 = s1.unchecked_sub(2);
    let s3 = s2.unchecked_mul(2);
    let s4 = s3.unchecked_shl(1);
    s4.unchecked_shr(2)
}
