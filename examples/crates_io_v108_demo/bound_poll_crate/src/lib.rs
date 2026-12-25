use std::ops::Bound;
use std::task::Poll;

pub fn bound_poll_demo() -> u64 {
    let mut acc: u64 = 0;

    let b1 = Bound::Included(10);
    if b1.is_included() {
        acc += 1;
    }
    acc += b1.value();

    let b2 = Bound::Excluded(5);
    if b2.is_excluded() {
        acc += 1;
    }
    acc += b2.unwrap_or(99);

    let b3 = Bound::Unbounded();
    if b3.is_unbounded() {
        acc += 1;
    }
    acc += b3.unwrap_or(7);

    let p1 = Poll::Ready(12);
    if p1.is_ready() {
        acc += 1;
    }
    acc += p1.value();

    let p2 = Poll::Pending();
    if p2.is_pending() {
        acc += 1;
    }
    acc += p2.unwrap_or(3);

    acc
}
