use std::rc::Rc;
use std::sync::Arc;

pub fn rc_arc_demo() -> u64 {
    let r1 = Rc::new(15);
    let r2 = Rc::clone(&r1);
    let cnt = Rc::strong_count(&r1);
    let same = Rc::ptr_eq(&r1, &r2);
    let a = Arc::new(10);
    let a_val = Arc::into_inner(a).unwrap();
    // cnt=2, same=1, a_val=10, r1.as_ref()=15 -> 15 + 10 + 2 + 1 = 28
    let mut out = r1.as_ref() + a_val + cnt;
    if same { out = out + 1; }
    out
}

pub fn box_demo() -> u64 {
    let b = Box::new(14);
    b.into_inner()
}