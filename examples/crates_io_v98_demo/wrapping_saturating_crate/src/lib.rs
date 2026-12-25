pub fn wrapping_saturating_demo() -> u64 {
    let w = Wrapping(10u64).add(5).mul(2).sub(4);
    let s = Saturating(10u64).sub(25).add(16);
    w.into_inner() + s.into_inner()
}
