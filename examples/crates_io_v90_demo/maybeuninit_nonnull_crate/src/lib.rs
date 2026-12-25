use std::mem::MaybeUninit;
use std::ptr::NonNull;

pub fn maybeuninit_demo() -> u64 {
    let mut m = MaybeUninit::uninit();
    m.write(20);
    let v = m.assume_init();
    let m2 = MaybeUninit::new(2);
    v + m2.assume_init_read()
}

pub fn nonnull_demo() -> u64 {
    let n0 = NonNull::new(0);
    let n1 = NonNull::new(64);
    let d = NonNull::dangling();
    if n0.is_none() && n1.is_some() && d.addr() == 8 { 20 } else { 0 }
}
