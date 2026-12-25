//! Pure #![no_std] math helper submodule for Stage 1 native compiler verification.

pub const STEP_SEED: u64 = 17;

pub fn poly_step(acc: u64, byte: u64) -> u64 {
    let mixed = acc.wrapping_mul(31) + byte;
    mixed ^ STEP_SEED
}
