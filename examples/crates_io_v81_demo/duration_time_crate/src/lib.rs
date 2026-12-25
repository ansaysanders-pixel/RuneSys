use std::time::Duration;

pub fn duration_units_demo() -> u64 {
    let d1 = Duration::from_secs(2);
    let d2 = Duration::from_millis(500);
    let sum = d1.saturating_add(d2);
    // sum = 2.5s -> as_secs()=2, subsec_millis()=500 -> 2 + 500/25 = 22
    sum.as_secs() + sum.subsec_millis() / 25
}

pub fn duration_checked_demo() -> u64 {
    let a = Duration::from_millis(25);
    let b = Duration::from_millis(5);
    let diff = a.checked_sub(b).unwrap();
    let z = Duration::ZERO;
    // diff = 20ms -> as_millis()=20; z.is_zero()=true -> 20
    if z.is_zero() { diff.as_millis() } else { 0 }
}