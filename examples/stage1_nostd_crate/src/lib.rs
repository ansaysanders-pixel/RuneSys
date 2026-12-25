#![no_std]
//! Second real multi-module #![no_std] crate compiled with zero C++.

pub mod math;

pub const TARGET_TAG: u64 = 42;

pub fn checksum_while(data: &[u8]) -> u64 {
    let mut i: u64 = 0;
    let mut acc: u64 = 1;
    let mut total: u64 = 0;
    for &b in data {
        acc = poly_step(acc, b as u64);
        total += acc;
        i += 1;
    }
    total ^ i
}

pub fn verify_nostd(data: &[u8]) -> u64 {
    let s = checksum_while(data);
    let fold = s.wrapping_mul(3);
    if fold != 0 && s != 0 {
        TARGET_TAG
    } else {
        1
    }
}
