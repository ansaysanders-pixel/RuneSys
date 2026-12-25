pub fn vec_grow_and_pop_sum(n: u64) -> u64 {
    let mut v = Vec::new();
    for i in 1..=n {
        v.push(i * 10);
    }
    // Mutate element 0 in place via index assignment
    v[0] += 5;
    let first = if let Some(x) = v.get(0) { x } else { 0 };
    let mut total: u64 = 0;
    while let Some(x) = v.pop() {
        total += x;
    }
    // For n=10: elements were [15, 20, 30, ..., 100], sum = 555, first = 15, v.len() == 0
    total + first + v.len()
}

pub fn slice_for_iter_weighted(data: &[u8]) -> u64 {
    let mut acc: u64 = 0;
    let mut idx: u64 = 1;
    for &b in data.iter() {
        acc += (b as u64) * idx;
        idx += 1;
    }
    acc
}

pub fn if_let_option_test(x: u64) -> u64 {
    let opt = if x > 10 { Some(x * 2) } else { None };
    if let Some(v) = opt {
        v + 1
    } else {
        99
    }
}
