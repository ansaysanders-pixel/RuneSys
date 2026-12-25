pub fn vec_str_v19_test() -> u64 {
    let mut v = Vec::new();
    v.push(10);
    v.push(30);
    v.push(40);
    v.insert(1, 20);
    let rm = v.remove(2);
    let tail = v.split_off(1);

    let mut s = String::from("Hi");
    let t = String::from("_Ab");
    s.push_str(&t);
    s.replace_byte(95, 45);
    let lo = s.to_ascii_lowercase();
    let up = s.to_ascii_uppercase();

    let b1 = if lo.contains_byte(104) { 100 } else { 0 };
    let b2 = if up.contains_byte(73) { 200 } else { 0 };
    let b3 = if s.contains_byte(45) { 50 } else { 0 };
    let last = tail.get(1).unwrap_or(0);
    rm + v.len() + tail.len() * 10 + last + b1 + b2 + b3
}

pub fn sat_arith_v19_test() -> u64 {
    let max_u: u64 = 18446744073709551615;
    let sa1 = 100u64.saturating_add(50);
    let sa2 = if max_u.saturating_add(10) == max_u { 10 } else { 0 };
    let sm1 = 12u64.saturating_mul(10);
    let sm2 = if max_u.saturating_mul(2) == max_u { 20 } else { 0 };
    let cm1 = 7u64.checked_mul(6).unwrap_or(0);
    let cm2 = max_u.checked_mul(2).unwrap_or(5);
    let ad1 = 10u64.abs_diff(35);
    let ad2 = 50u64.abs_diff(20);
    sa1 + sa2 + sm1 + sm2 + cm1 + cm2 + ad1 + ad2
}
