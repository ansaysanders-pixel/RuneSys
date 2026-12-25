pub fn ptr_provenance_demo() -> u64 {
    let p: u64 = std::ptr::without_provenance::<u8>(100);
    let q: u64 = p.byte_add(24).byte_sub(104);
    q.addr()
}

pub fn nonzero_new_get_demo() -> u64 {
    let a = std::num::NonZeroU64::new(20).unwrap().get();
    let b = std::num::NonZeroU64::new(0).unwrap_or(2);
    let c = std::num::NonZeroU64::new_unchecked(0).get();
    a + b + c
}
