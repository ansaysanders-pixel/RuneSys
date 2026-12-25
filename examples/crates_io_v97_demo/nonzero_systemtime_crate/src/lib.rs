pub fn nonzero_systemtime_demo() -> u64 {
    let z_none = if NonZeroU64::new(0).is_none() { 1u64 } else { 0u64 };
    let v16 = NonZeroU64::new(16).unwrap();
    let n = NonZeroU64::new_unchecked(16);
    let pow2 = if n.is_power_of_two() { 1u64 } else { 0u64 };
    let added = n.checked_add(3).unwrap();
    let mn = NonZeroU64::MIN;
    let m1 = mn.get();
    let t0 = SystemTime::UNIX_EPOCH;
    let t1 = SystemTime::now();
    let d_ok = if t1.duration_since(t0).unwrap() == 1700000000u64 { 1u64 } else { 0u64 };
    let t2 = t0.checked_add(100).unwrap();
    let sub_none = if t0.checked_sub(10).is_none() { 1u64 } else { 0u64 };
    let el = t1.elapsed().unwrap();
    z_none + v16 + pow2 + added + m1 + d_ok + (t2 / 50) + sub_none + el
}
