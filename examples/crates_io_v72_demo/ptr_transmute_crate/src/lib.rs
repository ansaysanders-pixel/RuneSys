pub fn ptr_null_eq_demo() -> u64 {
    let p: u64 = std::ptr::null::<u64>();
    let q: u64 = std::ptr::null_mut::<u64>();
    let a = if p.is_null() { 10u64 } else { 0u64 };
    let b = if std::ptr::eq(p, q) { 10u64 } else { 0u64 };
    let c = p.addr();
    a + b + c
}

pub fn mem_transmute_demo() -> u64 {
    let raw: u64 = 0x10016;
    let lo: u64 = std::mem::transmute::<u64, u8>(raw);
    let same = if std::ptr::addr_eq(lo, 22u64) { lo } else { 0u64 };
    same
}
