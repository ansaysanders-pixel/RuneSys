pub fn opt_pred_demo() -> u64 {
    let a = Some(10);
    let r1 = if a.is_some_and(|x| x > 5) { 10 } else { 0 };
    let r2 = if a.is_some_and(|x| x > 20) { 100 } else { 1 };
    let r3 = if a.is_none_or(|x| x == 10) { 5 } else { 0 };
    let b: Option<u64> = None;
    let r4 = if b.is_some_and(|x| x == 0) { 100 } else { 2 };
    let r5 = if b.is_none_or(|x| x > 99) { 4 } else { 0 };
    r1 + r2 + r3 + r4 + r5
}

pub fn res_pred_demo() -> u64 {
    let r1: Result<u64, u64> = Ok(12);
    let a1 = if r1.is_ok_and(|x| x == 12) { 8 } else { 0 };
    let a2 = if r1.is_err_and(|e| e == 12) { 100 } else { 2 };
    let r2: Result<u64, u64> = Err(7);
    let b1 = if r2.is_err_and(|e| e == 7) { 8 } else { 0 };
    let b2 = if r2.is_ok_and(|x| x == 7) { 100 } else { 2 };
    a1 + a2 + b1 + b2
}
