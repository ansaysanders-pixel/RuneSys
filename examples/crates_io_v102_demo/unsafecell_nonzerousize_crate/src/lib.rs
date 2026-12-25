pub fn unsafecell_nonzerousize_demo() -> u64 {
    let cell = UnsafeCell::new(10u64);
    let old = cell.replace(15u64);
    let cur = cell.into_inner();
    let nz0 = if NonZeroUsize::new(0u64).is_none() { 1u64 } else { 0u64 };
    let n = NonZeroUsize::new_unchecked(8u64);
    let p2 = if n.is_power_of_two() { 2u64 } else { 0u64 };
    let added = n.checked_add(5u64).unwrap();
    let mn = NonZeroUsize::MIN.get();
    old + cur + nz0 + p2 + added + mn
}
