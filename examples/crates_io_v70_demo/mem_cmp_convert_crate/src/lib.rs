pub fn mem_align_demo() -> u64 {
    let a = std::mem::align_of::<u32>();
    let b = std::mem::align_of::<u64>();
    let x: u64 = 10;
    let c = std::mem::size_of_val(&x);
    let d = std::convert::identity(2);
    a + b + c + d
}

pub fn cmp_by_key_demo() -> u64 {
    let r1 = std::cmp::min_by_key(12, 8, |x| x % 5);
    let r2 = std::cmp::max_by_key(12, 8, |x| x % 5);
    r1 + r2
}
