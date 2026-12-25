// Leaf dependency crate: generic Pair<T> + impl<T> + cross-crate helper

pub const PRIME_MOD: u64 = 1000000007;

pub struct Pair<T> {
    pub first: T,
    pub second: T,
}

impl<T> Pair<T> {
    pub fn new(a: T, b: T) -> Self {
        Pair { first: a, second: b }
    }

    pub fn swap(&mut self) {
        let tmp = self.first;
        self.first = self.second;
        self.second = tmp;
    }

    pub fn get_first(&self) -> T {
        self.first
    }

    pub fn get_second(&self) -> T {
        self.second
    }
}

pub fn mix64(a: u64, b: u64) -> u64 {
    ((a * 31) ^ (b * 17)) % PRIME_MOD
}
