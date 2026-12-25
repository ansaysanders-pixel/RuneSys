pub fn vec_copy_swap_slice_demo() -> u64 {
    let mut a = Vec::new();
    a.push(1);
    a.push(2);
    a.push(3);
    let mut b = Vec::new();
    b.push(10);
    b.push(20);
    b.push(30);
    a.swap_with_slice(&mut b);
    let mut c = Vec::new();
    c.push(0);
    c.push(0);
    c.push(0);
    c.copy_from_slice(&a);
    let mut d = Vec::new();
    d.push(0);
    d.push(0);
    d.push(0);
    d.clone_from_slice(&b);
    c[0] + c[2] + d[0] + d[2]
}

pub fn vec_copy_within_demo() -> u64 {
    let mut v = Vec::new();
    v.push(1);
    v.push(2);
    v.push(3);
    v.push(4);
    v.push(5);
    v.copy_within(0, 3, 2);
    v[0] + v[1] + v[2] + v[3] + v[4]
}
