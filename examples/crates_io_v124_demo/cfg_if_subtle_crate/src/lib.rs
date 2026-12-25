use fnv::FnvHasher;

// 1. Real crates.io cfg-if! conditional compilation cascade (Windows x86_64 MSVC target)
cfg_if::cfg_if! {
    if #[cfg(unix)] {
        fn platform_weight() -> u64 {
            100
        }
    } else if #[cfg(all(windows, target_arch = "x86_64", target_env = "msvc"))] {
        fn platform_weight() -> u64 {
            20
        }
    } else {
        fn platform_weight() -> u64 {
            999
        }
    }
}

cfg_if::cfg_if! {
    if #[cfg(target_pointer_width = "32")] {
        fn width_bonus() -> u64 {
            1
        }
    } else if #[cfg(target_endian = "big")] {
        fn width_bonus() -> u64 {
            2
        }
    } else {
        fn width_bonus() -> u64 {
            12
        }
    }
}

// 2. Real subtle::Choice constant-time cryptographic primitive core
//    Exercises: unsafe { core::ptr::read_volatile(&input) }, BitAnd/BitOr/BitXor/Not,
//    BitAndAssign/BitOrAssign/BitXorAssign, *self = ..., and .into() -> Choice::from
#[derive(Copy, Clone)]
pub struct Choice(u8);

fn black_box_u8(input: u8) -> u8 {
    unsafe { core::ptr::read_volatile(&input) }
}

impl Choice {
    pub fn from(input: u8) -> Choice {
        debug_assert!((input == 0) | (input == 1));
        Choice(black_box_u8(input))
    }

    pub fn unwrap_u8(&self) -> u8 {
        self.0
    }

    pub fn bitand(self, rhs: Choice) -> Choice {
        (self.0 & rhs.0).into()
    }

    pub fn bitor(self, rhs: Choice) -> Choice {
        (self.0 | rhs.0).into()
    }

    pub fn bitxor(self, rhs: Choice) -> Choice {
        (self.0 ^ rhs.0).into()
    }

    pub fn not(self) -> Choice {
        (1 & (!self.0)).into()
    }

    pub fn bitand_assign(&mut self, rhs: Choice) {
        *self = *self & rhs;
    }

    pub fn bitor_assign(&mut self, rhs: Choice) {
        *self = *self | rhs;
    }

    pub fn bitxor_assign(&mut self, rhs: Choice) {
        *self = *self ^ rhs;
    }
}

fn ct_eq_u64(a: u64, b: u64) -> Choice {
    let x = a ^ b;
    let y = (x | x.wrapping_neg()) >> 63;
    Choice::from((y ^ 1) as u8)
}

fn ct_select_u64(a: u64, b: u64, choice: Choice) -> u64 {
    let mask = (choice.unwrap_u8() as u64).wrapping_neg();
    (a & (!mask)) | (b & mask)
}

pub fn cfg_if_subtle_demo() -> u64 {
    // Verify cfg!(...) with real eval_cfg_predicate
    if !cfg!(all(windows, target_arch = "x86_64", not(unix))) {
        return 101;
    }
    if cfg!(any(unix, target_pointer_width = "32")) {
        return 102;
    }

    // Verify cfg_if::cfg_if! selected Windows x86_64 MSVC (20) + else fallback (12) = 32
    let w = platform_weight() + width_bonus();
    if w != 32 {
        return 103;
    }

    // Verify unmodified crates.io fnv-1.0.7 hash + subtle::Choice constant-time ops
    let mut h1 = FnvHasher::default();
    h1.write(b"foobar");
    let mut h2 = FnvHasher::default();
    h2.write(b"foobar");
    let mut h3 = FnvHasher::default();
    h3.write(b"baz");

    let eq_same = ct_eq_u64(h1.finish(), h2.finish());
    let eq_diff = ct_eq_u64(h1.finish(), h3.finish());
    if eq_same.unwrap_u8() != 1 || eq_diff.unwrap_u8() != 0 {
        return 104;
    }

    // Exercise BitAnd, BitOr, BitXor, Not, and compound assignments on Choice
    let mut c = eq_same & (!eq_diff); // 1 & 1 = 1
    c ^= Choice::from(1);             // 1 ^ 1 = 0
    c |= Choice::from(1);             // 0 | 1 = 1
    c &= Choice::from(1);             // 1 & 1 = 1
    if c.unwrap_u8() != 1 {
        return 105;
    }

    // Constant-time select: choice == 1 picks 10 -> 32 + 10 = 42
    let bonus = ct_select_u64(99, 10, c);
    w + bonus
}
