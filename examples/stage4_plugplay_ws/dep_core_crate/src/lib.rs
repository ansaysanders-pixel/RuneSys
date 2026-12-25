pub mod mode;
pub mod algo;

include!("gen_const.rs");

#[cfg(has_fast_hash)]
pub fn dep_score() -> u64 {
    let w = mode_weight(Mode::Fast);
    let s = acc_run(2);
    let b = env!("BUILD_BONUS");
    w + GEN_SEED + b + s
}

#[cfg(not(has_fast_hash))]
pub fn dep_score() -> u64 {
    999
}
