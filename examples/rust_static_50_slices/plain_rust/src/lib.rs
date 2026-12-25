// 100% pure idiomatic Rust — zero extern, zero #[no_mangle], zero unsafe.
pub const MAGIC_SEED: u64 = 7;

pub struct ItemBox {
    val: u64,
}

impl ItemBox {
    pub fn get(&self) -> u64 {
        self.val
    }
}

pub fn sum_u64_slice(xs: &[u64]) -> u64 {
    xs.iter().copied().fold(0u64, u64::wrapping_add)
}

pub fn make_seq(n: u64) -> Vec<u64> {
    (0..n).collect()
}

pub fn try_box(v: u64) -> Option<ItemBox> {
    if v == 0 { None } else { Some(ItemBox { val: v }) }
}

pub fn checked_box(v: u64) -> Result<ItemBox, &'static str> {
    if v == 0 { Err("zero") } else { Ok(ItemBox { val: v }) }
}
