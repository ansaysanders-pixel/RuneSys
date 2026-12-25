pub struct Acc {
    base: u64,
    step: u64,
}

pub fn acc_run(n: u64) -> u64 {
    let a = Acc { base: 1, step: 2 };
    let mut i: u64 = 0;
    let mut total: u64 = a.base;
    while i < n {
        total += a.step;
        i += 1;
    }
    total
}
