pub fn vec_sort_first_last_demo() -> u64 {
    let mut v = Vec::new();
    v.push(30);
    v.push(10);
    v.push(20);
    v.sort_unstable();
    let f = v.first_mut().unwrap();
    let l = v.last_mut().unwrap();
    let sf = v.split_first().unwrap();
    let sl = v.split_last().unwrap();
    f + l + sf.0 + sl.0
}

pub fn vec_strip_demo() -> u64 {
    let mut v = Vec::new();
    v.push(1);
    v.push(2);
    v.push(3);
    v.push(4);
    let mut p = Vec::new();
    p.push(1);
    p.push(2);
    let mut s = Vec::new();
    s.push(3);
    s.push(4);
    let mut bad = Vec::new();
    bad.push(9);
    let r1 = if v.strip_prefix(&p).is_some() { 10 } else { 0 };
    let r2 = if v.strip_suffix(&s).is_some() { 20 } else { 0 };
    let r3 = if v.strip_prefix(&bad).is_none() { 5 } else { 0 };
    r1 + r2 + r3
}
