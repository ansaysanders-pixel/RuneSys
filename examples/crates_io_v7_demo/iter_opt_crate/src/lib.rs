pub fn checked_div(a: u64, b: u64) -> Option<u64> {
    if b == 0 {
        None
    } else {
        Some(a / b)
    }
}

pub fn div_then_add(a: u64, b: u64, c: u64) -> Option<u64> {
    let q = checked_div(a, b)?;
    Some(q + c)
}

pub fn verify_v7_frontend() -> u64 {
    // 1. Local closure with capture
    let scale = 3;
    let linear = |x, y| x * scale + y;
    let c_val = linear(4, 5); // 4 * 3 + 5 = 17

    // 2. Fused range iterator chain: filter + map + fold
    let sum_even_sq = (1..=10)
        .filter(|x| x % 2 == 0)
        .map(|x| x * x)
        .fold(0, |acc, v| acc + v); // 4 + 16 + 36 + 64 + 100 = 220

    // 3. Fused skip + take + sum
    let slice_sum = (1..=10).skip(2).take(4).sum(); // 3 + 4 + 5 + 6 = 18

    // 4. Option combinators: map + and_then + unwrap_or
    let opt_ok = Some(10)
        .map(|v| v * 3)
        .and_then(|v| Some(v + 5))
        .unwrap_or(0); // 35

    // 5. Postfix '?' early-return propagation
    let q_ok = div_then_add(100, 4, 7).unwrap_or(0); // 25 + 7 = 32
    let q_err = div_then_add(100, 0, 7).unwrap_or(99); // 99

    if c_val == 17 && sum_even_sq == 220 && slice_sum == 18 && opt_ok == 35 && q_ok == 32 && q_err == 99 {
        42
    } else {
        1
    }
}
