use core::hash::Hasher;

pub trait ExactCtEq {
    fn width_bits(&self) -> u64;
    fn ct_eq_u8(&self, other: &Self) -> u8;
}

// Exact subtle-2.6.1 constant-time formula with zero extra casts, relying on
// Milestone 18 width-exact wrapping_neg() and exact prim_type method dispatch!
macro_rules! gen_exact_ct_eq {
    ($( ($t_u:ty, $bit_width:expr) ),* $(,)?) => {
        $(
            impl ExactCtEq for $t_u {
                fn width_bits(&self) -> u64 {
                    ($bit_width) as u64
                }
                fn ct_eq_u8(&self, other: &$t_u) -> u8 {
                    let x: $t_u = *self ^ *other;
                    let y: $t_u = (x | x.wrapping_neg()) >> (($bit_width) - 1);
                    (y ^ (1 as $t_u)) as u8
                }
            }
        )*
    };
}

gen_exact_ct_eq!(
    (u8, 8),
    (u16, 16),
    (u32, 32),
    (u64, 64),
    (usize, ::core::mem::size_of::<usize>() * 8),
);

fn check_param_dispatch(p8: u8, p16: u16, p32: u32) -> u64 {
    if p8.width_bits() != 8 || p16.width_bits() != 16 || p32.width_bits() != 32 {
        return 301;
    }
    if p8.wrapping_add(10) != 4 || p8.wrapping_neg() != 6 {
        return 302;
    }
    if p16.wrapping_add(10) != 4 || p16.wrapping_neg() != 6 {
        return 303;
    }
    if p32.wrapping_add(32) != 16 || p32.wrapping_neg() != 16 {
        return 304;
    }
    0
}

pub fn prim_width_dispatch_demo() -> u64 {
    // 1. Exact parameter prim_type dispatch + width-exact wrapping_add/neg
    let rc = check_param_dispatch(250, 65530, 0xFFFF_FFF0);
    if rc != 0 {
        return rc;
    }

    // 2. Width-exact wrapping_sub / wrapping_mul via `as u8` cast
    if (5 as u8).wrapping_sub(10) != 251 || (20 as u8).wrapping_mul(20) != 144 {
        return 305;
    }

    // 3. Natural method-call syntax x.method() dispatching to exact u8/u16/u32/u64/usize impls
    let a8: u8 = 42;
    let b8: u8 = 42;
    let c8: u8 = 99;
    let a16: u16 = 1000;
    let b16: u16 = 1000;
    let c16: u16 = 2000;
    let a32: u32 = 0x1234_5678;
    let b32: u32 = 0x1234_5678;
    let c32: u32 = 0x8765_4321;
    let a64: u64 = 0xCAFE_BABE_DEAD_BEEF;
    let b64: u64 = 0xCAFE_BABE_DEAD_BEEF;
    let aus: usize = 777;
    let bus: usize = 777;

    if a8.width_bits() != 8 || a16.width_bits() != 16 || a32.width_bits() != 32 || a64.width_bits() != 64 || aus.width_bits() != 64 {
        return 306;
    }
    if a8.ct_eq_u8(&b8) != 1 || a8.ct_eq_u8(&c8) != 0 {
        return 307;
    }
    if a16.ct_eq_u8(&b16) != 1 || a16.ct_eq_u8(&c16) != 0 {
        return 308;
    }
    if a32.ct_eq_u8(&b32) != 1 || a32.ct_eq_u8(&c32) != 0 || a64.ct_eq_u8(&b64) != 1 || aus.ct_eq_u8(&bus) != 1 {
        return 309;
    }

    // 4. Verify alongside unmodified crates.io adler2 & fnv
    if ::adler2::adler32_slice(b"Wikipedia") != 0x11E60398 {
        return 310;
    }
    let mut h = ::fnv::FnvHasher::default();
    h.write(b"foobar");
    if h.finish() != 0x85944171f73967e8 {
        return 311;
    }

    42
}
