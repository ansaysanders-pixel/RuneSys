pub fn opt_map_or_demo() -> u64 {
    let a = Some(5);
    let r1 = a.map_or(99, |x| x * 2);
    let b: Option<u64> = None;
    let r2 = b.map_or(7, |x| x * 2);
    let r3 = b.unwrap_or_else(|| 5);
    r1 + r2 + r3
}

pub fn res_map_or_else_demo() -> u64 {
    let ok_v: Result<u64, u64> = Ok(6);
    let r1 = ok_v.map_or_else(|e| e + 100, |x| x + 4);
    let err_v: Result<u64, u64> = Err(3);
    let r2 = err_v.map_or_else(|e| e * 2, |x| x + 100);
    let r3 = err_v.unwrap_or_else(|e| e + 1);
    r1 + r2 + r3
}
