pub fn bool_then_some_demo() -> u64 {
    let r1 = true.then_some(15).unwrap_or(0);
    let r2 = false.then_some(99).unwrap_or(7);
    r1 + r2
}

pub fn bool_then_lazy_demo() -> u64 {
    let mut hits = 0;
    let r1 = true.then(|| { hits = hits + 5; 10 }).unwrap_or(0);
    let r2 = false.then(|| { hits = hits + 100; 99 }).unwrap_or(5);
    r1 + r2 + hits
}
