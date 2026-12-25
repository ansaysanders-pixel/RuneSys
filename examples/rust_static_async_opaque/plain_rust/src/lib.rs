pub struct ScoreBag {
    items: Vec<u64>,
    label: String,
}

impl ScoreBag {
    pub fn new(seed: u64) -> Self {
        Self {
            items: vec![seed],
            label: String::from("bag"),
        }
    }

    pub fn push(&mut self, v: u64) -> u64 {
        self.items.push(v);
        self.items.len() as u64
    }

    pub fn total(&self) -> u64 {
        self.items.iter().copied().sum::<u64>() + (self.label.len() as u64)
    }
}

pub async fn async_compute_bonus(a: u64, b: u64) -> u64 {
    let h = tokio::spawn(async move { a.wrapping_add(b) });
    h.await.unwrap_or(0)
}

pub fn apply_cb(x: u64, cb: impl Fn(u64) -> u64) -> u64 {
    cb(x)
}
