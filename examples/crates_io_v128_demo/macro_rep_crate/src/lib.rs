use core::hash::Hasher;

pub trait CtBits {
    fn bit_width_tag(&self) -> u64;
    fn ct_is_zero(&self) -> u64;
}

// 1. Prefix scalar + multi-variable tuple repetition + trailing $(,)?
macro_rules! impl_ct_bits {
    ($trait_name:ident; $( ($t:ty, $bits:expr) ),* $(,)?) => {
        $(
            impl $trait_name for $t {
                fn bit_width_tag(&self) -> u64 {
                    ($bits) as u64
                }
                fn ct_is_zero(&self) -> u64 {
                    let x: $t = *self;
                    let y: $t = ((x | x.wrapping_neg()) as $t) >> (($bits) - 1);
                    (y ^ (1 as $t)) as u64
                }
            }
        )*
    };
}

impl_ct_bits!(
    CtBits;
    (u8, 8),
    (u16, 16),
    (u32, 32),
    (u64, 64),
    (usize, ::core::mem::size_of::<usize>() * 8),
);

// 2. Multi-variable key => expr repetition generating const items
macro_rules! define_consts {
    ($( $name:ident => $val:expr ),* $(,)?) => {
        $( const $name: u64 = $val; )*
    };
}

define_consts!(
    MAGIC_A => 10 + 5,
    MAGIC_B => 20 + 7,
);

// 3. Expression-level repetition with + separator
macro_rules! sum_all {
    ($( $x:expr ),+ $(,)?) => {
        0u64 $( + ($x as u64) )+
    };
}

pub fn macro_rep_demo() -> u64 {
    let a8: u8 = 0;
    let b8: u8 = 7;
    let a16: u16 = 0;
    let a32: u32 = 0;
    let b32: u32 = 12345;
    let a64: u64 = 0;
    let b64: u64 = 99999;
    let aus: usize = 0;

    if u8::bit_width_tag(&a8) != 8
        || u16::bit_width_tag(&a16) != 16
        || u32::bit_width_tag(&a32) != 32
        || u64::bit_width_tag(&a64) != 64
        || usize::bit_width_tag(&aus) != 64
    {
        return 201;
    }
    if u8::ct_is_zero(&a8) != 1 || u8::ct_is_zero(&b8) != 0 {
        return 202;
    }
    if u32::ct_is_zero(&a32) != 1 || u32::ct_is_zero(&b32) != 0 {
        return 203;
    }
    if a64.ct_is_zero() != 1 || b64.ct_is_zero() != 0 || usize::ct_is_zero(&aus) != 1 {
        return 204;
    }
    if MAGIC_A != 15 || MAGIC_B != 27 || (MAGIC_A + MAGIC_B) != 42 {
        return 205;
    }
    let total = sum_all!(1, 2, 3, 4, 5, 6, 7, 14,);
    if total != 42 {
        return 206;
    }

    // Verify alongside unmodified crates.io adler2 & fnv
    if ::adler2::adler32_slice(b"Wikipedia") != 0x11E60398 {
        return 207;
    }
    let mut h = ::fnv::FnvHasher::default();
    h.write(b"foobar");
    if h.finish() != 0x85944171f73967e8 {
        return 208;
    }

    42
}
