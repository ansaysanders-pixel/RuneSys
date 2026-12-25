pub fn slice_head<'a>(s: &'a str, n: usize) -> &'a str {
    if n <= s.len() { &s[..n] } else { s }
}

pub fn checked_label(prefix: &str, code: u64) -> Result<String, &'static str> {
    if code == 0 {
        Err("zero")
    } else {
        Ok(format!("{}-{}", prefix, code))
    }
}

pub fn make_adder(base: u64) -> Box<dyn Fn(u64) -> u64> {
    Box::new(move |x| x.wrapping_add(base))
}
