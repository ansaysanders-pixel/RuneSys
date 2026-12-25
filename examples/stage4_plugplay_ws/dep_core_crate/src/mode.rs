pub enum Mode {
    Fast = 1,
    Slow = 2,
}

pub fn mode_weight(m: u64) -> u64 {
    match m {
        Mode::Fast => 5,
        _ => 1,
    }
}
