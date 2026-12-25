use std::sync::atomic::{AtomicU64, AtomicBool, Ordering};

pub fn atomic_fetch_demo() -> u64 {
    let a = AtomicU64::new(10);
    let old1 = a.fetch_add(7, Ordering::SeqCst);
    let old2 = a.fetch_sub(2, Ordering::AcqRel);
    let cur = a.load(Ordering::Acquire);
    // old1=10, old2=17, cur=15 -> 10 + 15 = 25
    old1 + cur
}

pub fn atomic_cas_bool_demo() -> u64 {
    let a = AtomicU64::new(5);
    let r1 = a.compare_exchange(5, 12, Ordering::SeqCst, Ordering::Relaxed);
    let r2 = a.compare_exchange(99, 100, Ordering::SeqCst, Ordering::Relaxed);
    let flag = AtomicBool::new(false);
    let prev = flag.swap(true, Ordering::Release);
    let now = flag.load(Ordering::Acquire);
    // r1=Ok(5)->is_ok()=1, r2=Err(12)->is_err()=1, a.load()=12, prev=0, now=1
    // 12 + 5 = 17 (if r1.is_ok() && r2.is_err() && now && !prev)
    let mut bonus = 0;
    if r1.is_ok() { bonus = bonus + 2; }
    if r2.is_err() { bonus = bonus + 2; }
    if now { bonus = bonus + 1; }
    if !prev { bonus = bonus + 0; }
    a.load(Ordering::Relaxed) + bonus
}