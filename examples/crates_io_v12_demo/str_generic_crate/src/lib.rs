pub fn int_bits_ops(x: u64) -> u64 {
    let lz: u64 = x.leading_zeros();
    let tz: u64 = x.trailing_zeros();
    let cz: u64 = x.count_zeros();
    let ad: u64 = x.abs_diff(100);
    let cl: u64 = x.clamp(10, 50);
    let p2: u64 = if x.is_power_of_two() { 1 } else { 0 };
    lz + tz + cz + ad + cl + p2
}

pub fn string_case_and_rev() -> u64 {
    let mut a = String::new();
    a.push(72); // H
    a.push(105); // i
    let mut b = String::new();
    b.push(104); // h
    b.push(73); // I
    let eq_ci: u64 = if a.eq_ignore_ascii_case(b) { 1 } else { 0 };
    let has_i: u64 = if a.contains_byte(105) { 1 } else { 0 };
    a.reverse();
    let first: u64 = a.byte_at(0); // 105
    first + eq_ci * 10 + has_i * 100
}
