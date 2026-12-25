use std::marker::PhantomData;
use std::ptr::NonNull;

pub fn ptr_nonnull_demo() -> u64 {
    let mut acc: u64 = 0;

    let p1 = NonNull::dangling();
    acc += p1.addr();
    if p1.is_aligned_to(8) {
        acc += 1;
    }

    let p2 = NonNull::new(24);
    let p3 = p2.add(16);
    let p4 = p3.sub(8);
    acc += p4.offset_from(p1.addr());

    let ph = PhantomData::default();
    acc += ph.size_of();
    acc += ph.align_of();
    if ph.is_zst() {
        acc += 8;
    }

    acc
}
