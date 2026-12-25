impl JobRecord {
    pub fn bump_weight(&mut self, delta: u64) -> u64 {
        self.weight = self.weight.wrapping_add(delta);
        self.weight
    }
}

pub fn scale_sum<T: Copy + Into<u64>>(a: T, b: T, factor: u64) -> u64 {
    (a.into().wrapping_add(b.into())).wrapping_mul(factor)
}

pub fn format_tag(prefix: &str, code: u64) -> String {
    format!("{}:{}", prefix, code)
}
