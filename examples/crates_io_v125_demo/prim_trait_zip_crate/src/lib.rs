#[derive(Copy, Clone)]
pub struct Choice(u8);

impl Choice {
    pub fn from(input: u8) -> Choice {
        Choice(input)
    }

    pub fn unwrap_u8(&self) -> u8 {
        self.0
    }

    pub fn not(self) -> Choice {
        Choice(1 & (!self.0))
    }
}

// 1. Extension trait with default method implemented directly on primitive u64
pub trait ConstantTimeEq {
    fn ct_eq(&self, other: &Self) -> Choice;

    fn ct_ne(&self, other: &Self) -> Choice {
        !self.ct_eq(other)
    }
}

impl ConstantTimeEq for u64 {
    fn ct_eq(&self, other: &u64) -> Choice {
        let x = *self ^ *other;
        let y = (x | x.wrapping_neg()) >> 63;
        Choice::from((y ^ 1) as u8)
    }
}

// 2. Signed primitive extension trait on i64
pub trait SignedExt {
    fn abs_plus(&self, delta: i64) -> i64;
}

impl SignedExt for i64 {
    fn abs_plus(&self, delta: i64) -> i64 {
        let v = if *self < 0 { -*self } else { *self };
        v + delta
    }
}

// 3. Constant-time byte-slice equality using `for (ai, bi) in a.iter().zip(b.iter())`
fn ct_slice_eq(a: &[u8], b: &[u8]) -> Choice {
    if a.len() != b.len() {
        return Choice::from(0);
    }
    let mut acc: u8 = 1;
    for (ai, bi) in a.iter().zip(b.iter()) {
        let eq = (*ai as u64).ct_eq(&(*bi as u64)).unwrap_u8();
        acc &= eq;
    }
    Choice::from(acc)
}

// 4. Weighted checksum using `for (idx, b) in data.iter().enumerate()`
fn weighted_bytes(data: &[u8]) -> u64 {
    let mut sum: u64 = 0;
    for (idx, b) in data.iter().enumerate() {
        sum += (idx + 1) * (*b as u64);
    }
    sum
}

pub fn prim_trait_zip_demo() -> u64 {
    // Test primitive u64 extension trait + inherited default method ct_ne
    let x: u64 = 0x11E60398;
    let y: u64 = adler2::adler32_slice(b"Wikipedia") as u64;
    let z: u64 = 999;
    if x.ct_eq(&y).unwrap_u8() != 1 || x.ct_ne(&y).unwrap_u8() != 0 {
        return 101;
    }
    if x.ct_eq(&z).unwrap_u8() != 0 || x.ct_ne(&z).unwrap_u8() != 1 {
        return 102;
    }

    // Test signed i64 extension trait
    let neg: i64 = -15;
    if neg.abs_plus(5) != 20 {
        return 103;
    }

    // Test .iter().zip() on &[u8] slices
    if ct_slice_eq(b"RuneSys", b"RuneSys").unwrap_u8() != 1 {
        return 104;
    }
    if ct_slice_eq(b"RuneSys", b"RuneSyz").unwrap_u8() != 0 {
        return 105;
    }

    // Test .iter().zip() on [u64; 3] arrays: 2*3 + 4*5 + 1*6 = 6 + 20 + 6 = 32
    let v1 = [2, 4, 1];
    let v2 = [3, 5, 6];
    let mut dot: u64 = 0;
    for (a, b) in v1.iter().zip(v2.iter()) {
        dot += a * b;
    }
    if dot != 32 {
        return 106;
    }

    // Test .iter().enumerate() on &[u8] (b"\x01\x02\x03" -> 1*1 + 2*2 + 3*3 = 14)
    // and on [u64; 3] ([10, 20, 30] -> 0*10 + 1*20 + 2*30 = 80)
    let wb = weighted_bytes(b"ABC"); // 1*65 + 2*66 + 3*67 = 65 + 132 + 201 = 398
    if wb != 398 {
        return 107;
    }
    let arr = [10, 20, 30];
    let mut esum: u64 = 0;
    for (i, v) in arr.iter().enumerate() {
        esum += i * v;
    }
    if esum != 80 {
        return 108;
    }

    // Verify fnv-1.0.7 alongside adler2-2.0.1
    let mut h = fnv::FnvHasher::default();
    h.write(b"foobar");
    if h.finish() != 0x85944171f73967e8 {
        return 109;
    }

    // dot (32) + 10 = 42
    dot + 10
}
