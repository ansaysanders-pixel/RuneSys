pub fn ordering_typeid_demo() -> u64 {
    let lt = Ordering::Less;
    let eq = Ordering::Equal;
    let gt = Ordering::Greater;
    let a = if lt.is_lt() { 10u64 } else { 0u64 };
    let b = if eq.is_eq() { 10u64 } else { 0u64 };
    let c = if lt.reverse().is_gt() { 10u64 } else { 0u64 };
    let d = if eq.then(gt).is_gt() { 5u64 } else { 0u64 };
    let t1 = TypeId::of_id(1u64);
    let t2 = TypeId::of_id(1u64);
    let t3 = TypeId::of_id(2u64);
    let e = if t1.eq_id(t2) { 4u64 } else { 0u64 };
    let f = if t1.eq_id(t3) { 0u64 } else { 3u64 };
    a + b + c + d + e + f
}
