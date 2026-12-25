use std::cell::LazyCell;
use std::sync::{LazyLock, Once};

pub fn once_demo() -> u64 {
    let o = Once::new();
    let mut score = 0u64;
    if !o.is_completed() { score = score + 10; }
    o.call_once(1);
    if o.is_completed() { score = score + 10; }
    score
}

pub fn lazy_demo() -> u64 {
    let lc = LazyCell::new(12);
    let ll = LazyLock::new(10);
    LazyCell::force(lc) + ll.deref()
}
