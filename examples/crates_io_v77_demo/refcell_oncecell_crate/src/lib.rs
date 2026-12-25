pub fn refcell_borrow_demo() -> u64 {
    let rc = std::cell::RefCell::new(11u64);
    let prev = rc.replace(15u64);
    let cur = rc.borrow();
    prev + cur
}

pub fn oncecell_init_demo() -> u64 {
    let oc = std::cell::OnceCell::new();
    let v1 = oc.get_or_init(|| 10u64);
    let v2 = oc.get_or_init(|| 99u64);
    let oc2 = std::cell::OnceCell::from(6u64);
    let t = oc2.take().unwrap();
    if v1 == v2 { v1 + t } else { 0 }
}
