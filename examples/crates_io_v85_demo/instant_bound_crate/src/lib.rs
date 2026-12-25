use std::ops::Bound;
use std::time::{Duration, Instant};

pub fn instant_demo() -> u64 {
    let t0 = Instant::now();
    let d = Duration::from_millis(20);
    let t1 = t0.checked_add(d).unwrap();
    let diff = t1.duration_since(t0);
    let t2 = t0.checked_sub(Duration::from_millis(5)).unwrap();
    let sat = t2.saturating_duration_since(t0);
    let el = t0.elapsed();
    let mut score = diff.as_millis();
    if sat.is_zero() && el.is_zero() {
        score = score + 2;
    }
    score
}

pub fn bound_demo() -> u64 {
    let b1 = Bound::Included(12);
    let b2 = Bound::Excluded(8);
    let b3 = Bound::Unbounded;
    let b1c = b1.cloned();
    let mut score = 0u64;
    if b1c.is_included() { score = score + b1c.into_inner(); }
    if b2.is_excluded() { score = score + b2.into_inner(); }
    if b3.is_unbounded() { score = score + 0; }
    score
}
