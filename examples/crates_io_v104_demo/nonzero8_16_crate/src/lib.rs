pub fn nonzero8_16_demo() -> u64 {
    let z8 = if NonZeroU8::new(0u64).is_none() { 1u64 } else { 0u64 };
    let n8 = NonZeroU8::new_unchecked(16u64);
    let p8 = if n8.is_power_of_two() { 2u64 } else { 0u64 };
    let ov8 = if NonZeroU8::MAX.checked_add(1u64).is_none() { 1u64 } else { 0u64 };
    let a8 = n8.checked_add(4u64).unwrap();
    let n16 = NonZeroU16::new_unchecked(8u64);
    let s16 = n16.saturating_add(9u64).get();
    let mn16 = NonZeroU16::MIN.get();
    z8 + p8 + ov8 + a8 + s16 + mn16
}
