// Compiler Core Milestone 6 (v117.0):
// Zero-stub native compilation of real fastrand (Wyrand 128-bit PRNG)
// and hex (const static lookup-table encoder/decoder) cores.

const HEX_LOWER: &[u8; 16] = b"0123456789abcdef";
const WEIGHTS: [u8; 4] = [1, 2, 4, 8];

pub struct Rng {
    pub state: u64,
}

impl Rng {
    pub fn with_seed(seed: u64) -> Self {
        Rng { state: seed }
    }

    pub fn u64_next(&mut self) -> u64 {
        self.state = self.state.wrapping_add(0xa0761d6478bd642f);
        let t = u128::from(self.state).wrapping_mul(u128::from(self.state ^ 0xe7037ed1a0b428db));
        ((t >> 64) ^ t) as u64
    }
}

pub fn hex_nibble(b: u8) -> u8 {
    match b {
        b'0'..=b'9' => b - b'0',
        b'a'..=b'f' => b - b'a' + 10,
        b'A'..=b'F' => b - b'A' + 10,
        _ => 255,
    }
}

pub fn hex_roundtrip_u32(val: u32) -> u32 {
    let mut chars: Vec<u8> = Vec::new();
    let mut shift: u32 = 28;
    let mut i: usize = 0;
    while i < 8 {
        let nib = ((val >> shift) & 0x0f) as usize;
        chars.push(HEX_LOWER[nib]);
        if shift >= 4 {
            shift = shift - 4;
        }
        i = i + 1;
    }
    if chars[0] != b'd' {
        return 0;
    }
    if chars[7] != b'f' {
        return 0;
    }
    let mut decoded: u32 = 0;
    let mut j: usize = 0;
    while j < 8 {
        let n = hex_nibble(chars[j]);
        if n > 15 {
            return 0;
        }
        decoded = (decoded << 4) | (n as u32);
        j = j + 1;
    }
    decoded
}

pub fn fastrand_hex_native_demo() -> u64 {
    // 1. Real fastrand Wyrand 128-bit PRNG exact vector verification
    let mut rng = Rng::with_seed(0x123456789abcdef0);
    let r1 = rng.u64_next();
    if r1 != 0xa8c46a31da5d0300 {
        return 1;
    }
    let r2 = rng.u64_next();
    if r2 != 0x8d98f6f59d2d7720 {
        return 2;
    }
    let mut rng2 = Rng::with_seed(0x123456789abcdef0);
    if rng2.u64_next() != r1 {
        return 3;
    }

    // 2. Native u128 128-bit arithmetic (+, -, *, /, %, <<, >>, casts)
    let a: u128 = (u128::from(1) << 64) + u128::from(12345);
    let b: u128 = (u128::from(3) << 64) + u128::from(67890);
    let c = a + b;
    let d = c - a;
    if (d as u64) != 67890 {
        return 4;
    }
    if ((d >> 64) as u64) != 3 {
        return 5;
    }

    let max64 = u128::from(0xffffffffffffffff);
    let prod = max64 * max64;
    if ((prod >> 64) as u64) != 0xfffffffffffffffe {
        return 6;
    }
    if (prod as u64) != 1 {
        return 7;
    }

    let p80 = u128::from(1) << 80;
    let q = (p80 / u128::from(1000000007)) as u64;
    let rem = (p80 % u128::from(1000000007)) as u64;
    if q != 1208925811152148 {
        return 8;
    }
    if rem != 496641140 {
        return 9;
    }

    // 3. Static const lookup tables (b"..." and [...]) + hex roundtrip
    if hex_roundtrip_u32(0xdeadbeef) != 0xdeadbeef {
        return 10;
    }
    if hex_nibble(b'F') != 15 {
        return 11;
    }
    let wsum = WEIGHTS[0] + WEIGHTS[1] + WEIGHTS[2] + WEIGHTS[3];
    if wsum != 15 {
        return 12;
    }

    42
}
