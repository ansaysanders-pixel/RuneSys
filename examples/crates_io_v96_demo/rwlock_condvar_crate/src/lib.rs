pub fn rwlock_condvar_demo() -> u64 {
    let lock = RwLock::new(10u64);
    let a = lock.read().unwrap();
    lock.set(25);
    let c = lock.try_read().unwrap();
    let p = if lock.is_poisoned() { 100u64 } else { 0u64 };
    let cv = Condvar::new();
    let g = cv.wait(4).unwrap();
    cv.notify_one();
    cv.notify_all();
    a + c + g + cv.wait_count() + cv.notify_count() + p
}
