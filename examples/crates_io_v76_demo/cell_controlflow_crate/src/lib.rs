pub fn cell_interior_mut_demo() -> u64 {
    let c1 = std::cell::Cell::new(5u64);
    let c2 = std::cell::Cell::new(12u64);
    let old = c1.replace(8u64);
    c1.swap(c2);
    let taken = c1.take();
    c2.set(c2.get() + 1u64);
    old + taken + c2.into_inner()
}

pub fn controlflow_map_demo() -> u64 {
    let c = std::ops::ControlFlow::Continue(4u64).map_continue(|x| x * 2 + 2);
    let b = std::ops::ControlFlow::Break(3u64).map_break(|x| x + 3);
    c.continue_value().unwrap() + b.break_value().unwrap()
}
