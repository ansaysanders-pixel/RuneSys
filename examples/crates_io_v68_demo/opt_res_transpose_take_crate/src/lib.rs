pub fn transpose_demo() -> u64 {
    let a: Option<Result<u64, u64>> = Some(Ok(10));
    let r1 = a.transpose().unwrap().unwrap();
    let b: Option<Result<u64, u64>> = Some(Err(5));
    let r2 = b.transpose().unwrap_or_else(|e| e);
    let c: Option<Result<u64, u64>> = None;
    let r3 = if c.transpose().unwrap().is_none() { 3 } else { 0 };
    let d: Result<Option<u64>, u64> = Ok(None);
    let r4 = if d.transpose().is_none() { 4 } else { 0 };
    r1 + r2 + r3 + r4
}

pub fn take_if_demo() -> u64 {
    let mut x = Some(12);
    let r1 = x.take_if(|v| v > 20).unwrap_or(2);
    let r2 = x.take_if(|v| v == 12).unwrap_or(0);
    let r3 = if x.is_none() { 6 } else { 0 };
    r1 + r2 + r3
}
