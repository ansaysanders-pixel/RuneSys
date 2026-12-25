pub enum Expr {
    Zero,
    Lit(u64),
    Double(u64),
}

pub fn eval_expr(kind: u64, val: u64) -> u64 {
    let e = if kind == 0 {
        Expr::Zero
    } else if kind == 1 {
        Expr::Lit(val)
    } else {
        Expr::Double(val)
    };
    match e {
        Expr::Zero => 0,
        Expr::Lit(x) => x + 1,
        Expr::Double(x) => x * 2,
        _ => 999,
    }
}

pub fn string_grow_test() -> u64 {
    let mut s = String::new();
    for i in 0..20 {
        s.push(65 + i);
    }
    // 20 bytes pushed (triggers >16 grow): s.len() == 20, byte_at(0) == 65 ('A'), byte_at(19) == 84 ('T')
    s.len() + s.byte_at(0) + s.byte_at(19)
}

pub fn hashmap_ops_test() -> u64 {
    let mut m = HashMap::new();
    m.insert(10, 100);
    m.insert(20, 200);
    m.insert(10, 150);
    let a = m.get(10).unwrap_or(0);
    let has20 = if m.contains_key(20) { 1 } else { 0 };
    let rem = match m.remove(20) {
        Some(v) => v,
        None => 0,
    };
    let after = if m.contains_key(20) { 1000 } else { 0 };
    // a=150, has20=1, rem=200, m.len()=1, after=0 -> 352
    a + has20 + rem + m.len() + after
}
