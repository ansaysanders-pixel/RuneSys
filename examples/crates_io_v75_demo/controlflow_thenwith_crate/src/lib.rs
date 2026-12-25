pub fn controlflow_demo() -> u64 {
    let c = std::ops::ControlFlow::Continue(15u64);
    let b = std::ops::ControlFlow::Break(17u64);
    let mut sum = 0u64;
    if c.is_continue() {
        sum += c.continue_value().unwrap();
    }
    if b.is_break() {
        sum += b.break_value().unwrap();
    }
    sum
}

pub fn ordering_then_with_demo() -> u64 {
    let o = 4u64.cmp(4u64).then_with(|| 9u64.cmp(3u64));
    let r = std::cmp::Reverse(10u64).get();
    if o.is_gt() { r } else { 0 }
}
