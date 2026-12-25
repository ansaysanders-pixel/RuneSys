pub fn div_rem(a: u64, b: u64) -> (u64, u64) {
    (a / b, a % b)
}

pub fn classify_byte(b: u8) -> u64 {
    match b {
        b'0'..=b'9' => 1,
        b'a'..=b'z' => 2,
        x if x > 200 => 3,
        _ => 0,
    }
}

pub fn sum_digits_slice(data: &[u8]) -> u64 {
    data.iter()
        .filter(|b| b >= 48 && b <= 57)
        .map(|b| b - 48)
        .fold(0, |acc, d| acc + d)
}

pub fn verify_v8_frontend(data: &[u8]) -> u64 {
    // 1. Tuple construction + destructuring
    let (q, r) = div_rem(47, 5); // q = 9, r = 2

    // 2. Match range patterns + match guards
    let c1 = classify_byte(b'7'); // 1
    let c2 = classify_byte(b'm'); // 2
    let c3 = classify_byte(220);  // 3
    let c4 = classify_byte(b'!'); // 0

    // 3. Slice iterator chain fusion: "a1b2c3d4" -> 1+2+3+4 = 10
    let dsum = sum_digits_slice(data);

    if q == 9 && r == 2 && c1 == 1 && c2 == 2 && c3 == 3 && c4 == 0 && dsum == 10 {
        42
    } else {
        1
    }
}
