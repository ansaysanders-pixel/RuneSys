pub fn str_strip_demo() -> u64 {
    let s = String::from("hello_world");
    let p = String::from("hello_");
    let suf = String::from("_world");
    let bad = String::from("xyz");
    let r1 = if s.strip_prefix(&p).is_some() { 10 } else { 0 };
    let r2 = if s.strip_suffix(&suf).is_some() { 20 } else { 0 };
    let r3 = if s.strip_prefix(&bad).is_none() { 7 } else { 0 };
    r1 + r2 + r3
}

pub fn vec_split_at_get_mut_demo() -> u64 {
    let mut v = Vec::new();
    v.push(10);
    v.push(20);
    v.push(30);
    v.push(40);
    let g1 = v.get_mut(2).unwrap();
    let g2 = v.get_mut(9).unwrap_or(5);
    let pair = v.split_at(2);
    let ok_p = if pair.0 != 0 && pair.1 != 0 { 10 } else { 0 };
    g1 + g2 + ok_p
}
