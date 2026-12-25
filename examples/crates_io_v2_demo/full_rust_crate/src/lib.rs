//! Full-frontend crates.io compatibility test crate:
//! - macro_rules! expansion + cfg!()
//! - struct memory layout + &self / &mut self + impl Default
//! - enum discriminants + match expression
//! - generic monomorphization <T, const K: u64> + turbofish ::<u32, 3>
//! - core/std mapping (u32::from, Option::Some/unwrap_or, core::mem::size_of, count_ones, min/max)

macro_rules! mix_step {
    ($x:expr, $shift:expr) => {
        (($x) ^ (($x) >> ($shift)))
    };
}

pub const ADLER_MOD: u32 = 65521;

pub enum Mode {
    Fast = 1,
    Strict = 2,
}

pub struct RollingAdler {
    a: u16,
    b: u16,
}

impl Default for RollingAdler {
    fn default() -> Self {
        RollingAdler { a: 1, b: 0 }
    }
}

impl RollingAdler {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn write_slice(&mut self, bytes: &[u8]) {
        let mut a = u32::from(self.a);
        let mut b = u32::from(self.b);
        for &byte in bytes {
            a = (a + u32::from(byte)) % ADLER_MOD;
            b = (b + a) % ADLER_MOD;
        }
        self.a = a as u16;
        self.b = b as u16;
    }

    pub fn checksum(&self) -> u32 {
        (u32::from(self.b) << 16) | u32::from(self.a)
    }
}

pub fn scale_mix<T, const K: u64>(x: T, y: T) -> T {
    let mixed = mix_step!(x, 4);
    ((mixed * K) + y) as T
}

pub fn verify_v2(data: &[u8]) -> u64 {
    // 1. Struct layout + Default + &mut self + &self + u32::from
    let mut h = RollingAdler::new();
    h.write_slice(data);
    let sum = h.checksum();
    let adler_ok = sum == 0x00290010;

    // 2. Generic monomorphization + const generic + macro_rules!
    let gval = scale_mix::<u32, 3>(16, 5);
    // mix_step!(16, 4) = 16 ^ 1 = 17; 17 * 3 + 5 = 56
    let gen_ok = gval == 56;

    // 3. Enum + match
    let mode = Mode::Strict;
    let mscore = match mode {
        Mode::Fast => 10,
        Mode::Strict => 20,
        _ => 0,
    };
    let match_ok = mscore == 20;

    // 4. core/std mapping: Option + size_of + count_ones + cfg!
    let opt_v = Option::Some(12).unwrap_or(0);
    let st_sz = core::mem::size_of::<RollingAdler>();
    let bits = (0x0F as u64).count_ones();
    let is_le = cfg!(target_endian = "little");
    let std_ok = (opt_v == 12) && (st_sz == 16) && (bits == 4) && is_le;

    if adler_ok && gen_ok && match_ok && std_ok {
        42
    } else {
        1
    }
}
