pub fn controlflow_reverse_demo() -> u64 {
    let c = ControlFlow::Continue(20u64);
    let b = ControlFlow::Break(15u64);
    let c_ok = if c.is_continue() { 1u64 } else { 0u64 };
    let b_ok = if b.is_break() { 1u64 } else { 0u64 };
    let cv = c.continue_value().unwrap();
    let bv = b.break_value().unwrap();
    let r1 = Reverse(3u64);
    let ord = r1.cmp(10);
    let inner = r1.into_inner();
    c_ok + b_ok + cv + bv + ord + inner
}
