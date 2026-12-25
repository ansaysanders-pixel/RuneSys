pub fn carrying_demo(x: u64) -> u64 {
    let t1 = x.overflowing_add(5);
    let t2 = x.overflowing_sub(12);
    let t3 = x.carrying_add(20, 1);
    let t4 = x.borrowing_sub(3, 1);
    t1.0 + t2.1 + t3.0 + t4.0
}

pub fn overflowing_shift_neg_demo(a: u64) -> u64 {
    let s1 = a.overflowing_shl(2);
    let s2 = a.overflowing_shl(66);
    let s3 = (40u64).overflowing_shr(2);
    let n1 = (0u64).overflowing_neg();
    let n2 = a.overflowing_neg();
    s1.0 + s2.1 + s3.0 + n1.1 + n2.1
}
