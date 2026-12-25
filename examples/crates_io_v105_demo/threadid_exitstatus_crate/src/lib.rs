pub fn threadid_exitstatus_demo() -> u64 {
    let t0 = ThreadId::current();
    let t1 = ThreadId::from_u64(1u64);
    let t2 = ThreadId::from_u64(7u64);
    let eq_ok = if t0.eq_id(t1) { 10u64 } else { 0u64 };
    let ne_ok = if t0.eq_id(t2) { 0u64 } else { 10u64 };
    let id_val = t2.as_u64();
    let st0 = ExitStatus::from_raw(0u64);
    let st1 = ExitStatus::from_raw(5u64);
    let s_ok = if st0.success() { 10u64 } else { 0u64 };
    let c1 = st1.code().unwrap();
    eq_ok + ne_ok + id_val + s_ok + c1
}
