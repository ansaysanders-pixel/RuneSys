pub fn str_make_case_v32_test() -> u64 {
    let mut s = String::from("AbC12");
    s.make_ascii_lowercase();
    let mut score: u64 = 0;
    if s.contains_byte(97) { score += 20; }
    if s.contains_byte(99) { score += 20; }
    s.make_ascii_uppercase();
    if s.contains_byte(65) { score += 20; }
    if s.contains_byte(67) { score += 20; }
    score += s.len();
    score
}

pub fn euclid_ascii_v32_test() -> u64 {
    let a: u64 = 100;
    let q = a.div_euclid(7);
    let r = a.rem_euclid(7);
    let sd = a.saturating_div(4);
    let mut score: u64 = q + r + sd;
    let b1: u64 = 127;
    if b1.is_ascii() { score += 20; }
    let b2: u64 = 128;
    if b2.is_ascii() { score += 1; }
    score
}
