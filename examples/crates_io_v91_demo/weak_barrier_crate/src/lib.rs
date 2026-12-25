use std::sync::{Arc, Barrier, Weak};

pub fn weak_demo() -> u64 {
    let w0 = Weak::new();
    let r = Arc::new(25);
    let w1 = Arc::downgrade(r);
    if w0.strong_count() == 0 && w0.upgrade().is_none() && w1.strong_count() == 1 && w1.upgrade().is_some() {
        22
    } else {
        0
    }
}

pub fn barrier_demo() -> u64 {
    let b = Barrier::new(2);
    let r1 = b.wait();
    let r2 = b.wait();
    if !r1.is_leader() && r2.is_leader() { 20 } else { 0 }
}
