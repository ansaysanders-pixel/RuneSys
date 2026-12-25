pub fn test_option_combinators() -> u64 {
    let a: Option<u64> = Some(10);
    let b: Option<u64> = Some(20);
    let n: Option<u64> = None;
    let v_and = a.and(b).expect(1);
    let v_or = n.or(b).unwrap();
    let v_xor1 = a.xor(n).unwrap();
    let v_xor2 = if a.xor(b).is_none() { 1 } else { 0 };
    // 20 + 20 + 10 + 1 = 51
    v_and + v_or + v_xor1 + v_xor2
}

pub fn test_result_combinators() -> u64 {
    let ok1: Result<u64, u64> = Ok(30);
    let err1: Result<u64, u64> = Err(7);
    let v_ok = ok1.ok().unwrap();
    let v_err = err1.err().unwrap();
    let v_ex = err1.expect_err(2);
    let v_or = err1.or(ok1).unwrap();
    // 30 + 7 + 7 + 30 = 74
    v_ok + v_err + v_ex + v_or
}
