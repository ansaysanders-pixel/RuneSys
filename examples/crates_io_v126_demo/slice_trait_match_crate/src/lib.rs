#[derive(Copy, Clone)]
pub struct Choice(u8);

impl Choice {
    pub fn from(v: u8) -> Choice {
        Choice(v)
    }
    pub fn unwrap_u8(&self) -> u8 {
        self.0
    }
    pub fn not(self) -> Choice {
        Choice(1 & (!self.0))
    }
}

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

// 1. Unsized slice extension trait: impl ConstantTimeEq for [u8]
impl ConstantTimeEq for [u8] {
    fn ct_eq(&self, rhs: &[u8]) -> Choice {
        if self.len() != rhs.len() {
            return Choice::from(0);
        }
        let mut acc: u8 = 1;
        for (a, b) in self.iter().zip(rhs.iter()) {
            acc &= (*a as u64).ct_eq(&(*b as u64)).unwrap_u8();
        }
        Choice::from(acc)
    }
}

// 2. Unsized slice extension trait with range/OR/guard match hex decoder
pub trait SliceHexExt {
    fn hex_nibble_sum(&self) -> u64;
}

impl SliceHexExt for [u8] {
    fn hex_nibble_sum(&self) -> u64 {
        let mut total: u64 = 0;
        for &b in self.iter() {
            let v: u64 = match b {
                b'0'..=b'9' => (b - b'0') as u64,
                b'a'..=b'f' => (b - b'a' + 10) as u64,
                b'A'..=b'F' => (b - b'A' + 10) as u64,
                _ => 0,
            };
            total += v;
        }
        total
    }
}

fn check_slices(a: &[u8], b: &[u8], c: &[u8]) -> u64 {
    // Direct method calls on &[u8] via impl Trait for [u8] (including inherited ct_ne)
    if a.ct_eq(b).unwrap_u8() != 1 || a.ct_ne(b).unwrap_u8() != 0 {
        return 101;
    }
    if a.ct_eq(c).unwrap_u8() != 0 || a.ct_ne(c).unwrap_u8() != 1 {
        return 102;
    }
    // "1aF9" -> 1 + 10 + 15 + 9 = 35
    let hsum = a.hex_nibble_sum();
    if hsum != 35 {
        return 103;
    }
    hsum
}

fn classify_choice(score: u64) -> Choice {
    // Full struct return-type propagation through match (range + OR + guard)
    match score {
        0..=9 => Choice::from(0),
        10 | 20 | 30 => Choice::from(1),
        n if n > 50 => Choice::from(1),
        _ => Choice::from(0),
    }
}

pub fn slice_trait_match_demo() -> u64 {
    let hsum = check_slices(b"1aF9", b"1aF9", b"1aF8");
    if hsum != 35 {
        return hsum;
    }

    // Verify Choice struct type preserved directly across match arms
    let c0 = classify_choice(5);
    let c1 = classify_choice(20);
    let c2 = classify_choice(75);
    let c3 = classify_choice(40);
    if c0.unwrap_u8() != 0 || c1.unwrap_u8() != 1 || c2.unwrap_u8() != 1 || c3.unwrap_u8() != 0 {
        return 104;
    }

    // Verify signed i64 preserved across match
    let s = match 1u64 {
        1 => -7i64,
        _ => 7i64,
    };
    if s >= 0 {
        return 105;
    }

    // Verify unmodified crates.io adler2 + fnv
    if adler2::adler32_slice(b"Wikipedia") != 0x11E60398 {
        return 106;
    }
    let mut fh = fnv::FnvHasher::default();
    fh.write(b"foobar");
    if fh.finish() != 0x85944171f73967e8 {
        return 107;
    }

    // hsum (35) + (-s) (7) = 42
    hsum + ((-s) as u64)
}
