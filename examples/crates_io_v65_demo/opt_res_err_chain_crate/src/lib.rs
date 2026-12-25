pub fn opt_ok_or_else_demo() -> u64 {
    let a: Option<u64> = Some(10);
    let r1 = a.ok_or_else(|| 99).unwrap_or(0);
    let b: Option<u64> = None;
    let r2 = b.ok_or_else(|| 7).map_err(|e| e + 5).unwrap_or_else(|e| e);
    r1 + r2
}

pub fn or_else_chain_demo() -> u64 {
    let o: Option<u64> = None;
    let r1 = o.or_else(|| Some(8)).unwrap_or(0);
    let r: Result<u64, u64> = Err(4);
    let r2 = r.map_err(|e| e * 2).or_else(|e| Ok(e + 4)).unwrap_or(0);
    r1 + r2
}
