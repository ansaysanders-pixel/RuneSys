pub fn opt_zip_demo() -> u64 {
    let a = Some(6);
    let b = Some(7);
    let n: Option<u64> = None;
    let z1 = if a.zip(b).is_some() { 5 } else { 0 };
    let z2 = if a.zip(n).is_none() { 4 } else { 0 };
    let zw1 = a.zip_with(b, |x, y| x + y).unwrap_or(0);
    let zw2 = a.zip_with(n, |x, y| x + y).unwrap_or(2);
    z1 + z2 + zw1 + zw2
}

pub fn opt_get_or_insert_with_demo() -> u64 {
    let mut o: Option<u64> = None;
    let v1 = o.get_or_insert_with(|| 9);
    let v2 = o.get_or_insert_with(|| 99);
    v1 + v2
}
