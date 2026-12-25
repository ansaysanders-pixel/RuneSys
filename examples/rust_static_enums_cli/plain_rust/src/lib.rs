// 100% pure idiomatic Rust — zero extern, zero #[no_mangle], zero unsafe.
pub enum Status {
    Ok = 0,
    Warn = 1,
    Err = 2,
}

pub enum Event {
    Ping,
    Add(u64),
    Pair(u64, u64),
}

impl Event {
    pub fn make_pair(a: u64, b: u64) -> Self {
        Event::Pair(a, b)
    }

    pub fn payload_sum(&self) -> u64 {
        match self {
            Event::Ping => 0,
            Event::Add(x) => *x,
            Event::Pair(a, b) => a.wrapping_add(*b),
        }
    }
}

pub fn classify_status(v: u64) -> Status {
    if v == 0 {
        Status::Ok
    } else if v < 10 {
        Status::Warn
    } else {
        Status::Err
    }
}

pub fn status_score(s: Status) -> u64 {
    match s {
        Status::Ok => 1,
        Status::Warn => 3,
        Status::Err => 5,
    }
}

pub fn combine_pair<'a, T: Into<u64>, U: Into<u64>>(label: &'a str, a: T, b: U) -> u64 {
    (label.len() as u64).wrapping_add(a.into()).wrapping_add(b.into())
}
