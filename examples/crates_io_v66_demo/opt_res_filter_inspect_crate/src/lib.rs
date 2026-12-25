pub fn opt_filter_inspect_demo() -> u64 {
    let mut seen = 0;
    let a = Some(12);
    let r1 = a.filter(|x| x > 10).inspect(|x| { seen = seen + x; }).unwrap_or(0);
    let r2 = a.filter(|x| x > 50).inspect(|x| { seen = seen + 100; }).unwrap_or(3);
    r1 + r2 + seen
}

pub fn res_inspect_demo() -> u64 {
    let mut log = 0;
    let ok_v: Result<u64, u64> = Ok(5);
    let a1 = ok_v.inspect(|x| { log = log + x; }).inspect_err(|e| { log = log + 100; }).unwrap_or(0);
    let err_v: Result<u64, u64> = Err(4);
    let a2 = err_v.inspect(|x| { log = log + 100; }).inspect_err(|e| { log = log + e; }).unwrap_or(1);
    a1 + a2 + log
}
