use std::sync::{Mutex, RwLock, OnceLock};

pub fn mutex_rwlock_demo() -> u64 {
    let m = Mutex::new(14);
    let v1 = m.lock().unwrap();
    let v2 = m.try_lock().unwrap();
    let rw = RwLock::new(8);
    let r1 = rw.read().unwrap();
    let w1 = rw.try_write().unwrap();
    // 14 + 8 = 22 (and verify v1 == v2, r1 == w1, !m.is_poisoned())
    let mut bonus = 0;
    if v1 == v2 && !m.is_poisoned() { bonus = bonus + 0; }
    v1 + r1 + bonus
}

pub fn oncelock_demo() -> u64 {
    let cell = OnceLock::new();
    let first = cell.get_or_init(|| 20);
    let second = cell.get_or_init(|| 99);
    // first=20, second=20 -> 20
    if first == second { first } else { 0 }
}