use std::mem::ManuallyDrop;
use std::task::Poll;

pub fn poll_demo() -> u64 {
    let p1 = Poll::Ready(18);
    let p2 = Poll::Pending;
    let mut score = 0u64;
    if p1.is_ready() && !p1.is_pending() { score = score + p1.into_inner(); }
    if p2.is_pending() && !p2.is_ready() { score = score + p2.unwrap_or(4); }
    score
}

pub fn mdrop_demo() -> u64 {
    let m = ManuallyDrop::new(20);
    let r = m.deref();
    let v = ManuallyDrop::into_inner(m);
    if r == 20 { v } else { 0 }
}
