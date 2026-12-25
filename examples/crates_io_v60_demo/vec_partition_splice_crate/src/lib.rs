pub fn vec_partition_select_demo() -> u64 {
    let mut v = Vec::new();
    v.push(10);
    v.push(20);
    v.push(30);
    v.push(40);
    v.push(50);
    let p1 = v.partition_point(25);
    let p2 = v.partition_point(10);
    let p3 = v.partition_point(99);
    let mut u = Vec::new();
    u.push(40);
    u.push(10);
    u.push(50);
    u.push(20);
    u.push(30);
    let med = u.select_nth_unstable(2);
    p1 + p2 + p3 + med
}

pub fn vec_splice_demo() -> u64 {
    let mut a = Vec::new();
    a.push(1);
    a.push(2);
    a.push(3);
    a.push(4);
    let mut rep = Vec::new();
    rep.push(10);
    rep.push(20);
    rep.push(30);
    a.splice(1, 3, &rep);
    a.len() + a[0] + a[1] + a[3] + a[4]
}
