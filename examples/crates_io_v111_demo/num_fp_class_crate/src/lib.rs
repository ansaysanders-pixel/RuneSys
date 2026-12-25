use std::num::{FpCategory, IntErrorKind};

pub fn num_fp_class_demo() -> u64 {
    let mut acc: u64 = 0;

    let f0 = FpCategory::Nan();
    if f0.is_nan() { acc += 5; }
    if !f0.is_finite() { acc += 5; }

    let f1 = FpCategory::Infinite();
    if f1.is_infinite() { acc += 5; }

    let f2 = FpCategory::Zero();
    if f2.is_zero() { acc += 4; }
    if f2.is_finite() { acc += 3; }

    let f3 = FpCategory::Subnormal();
    if f3.is_subnormal() { acc += 3; }

    let f4 = FpCategory::Normal();
    if f4.is_normal() { acc += 3; }
    acc += f4.code();

    let e0 = IntErrorKind::Empty();
    if e0.is_empty() { acc += 2; }

    let e1 = IntErrorKind::InvalidDigit();
    if e1.is_invalid_digit() { acc += 2; }

    let e2 = IntErrorKind::PosOverflow();
    if e2.is_pos_overflow() { acc += 2; }
    if e2.is_overflow() { acc += 2; }

    let e3 = IntErrorKind::NegOverflow();
    if e3.is_neg_overflow() { acc += 1; }

    let e4 = IntErrorKind::Zero();
    if e4.is_zero() { acc += 1; }

    acc
}
