pub fn hint_black_box_demo() -> u64 {
    let a = std::hint::black_box(19u64);
    std::hint::spin_loop();
    let b = std::mem::zeroed::<u64>();
    let tmp = 99u64;
    std::mem::drop(tmp);
    a + b + 3
}

pub fn mem_needs_drop_demo() -> u64 {
    let p_drop = if std::mem::needs_drop::<u64>() { 100u64 } else { 10u64 };
    let s_drop = if std::mem::needs_drop::<String>() { 10u64 } else { 0u64 };
    let leak_val = 7u64;
    std::mem::forget(leak_val);
    p_drop + s_drop
}
