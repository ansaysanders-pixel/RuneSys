pub fn socketaddr_nonzero32_demo() -> u64 {
    let sa = SocketAddr::V4(2130706433u64, 8080u64);
    let is4 = if sa.is_ipv4() { 5u64 } else { 0u64 };
    sa.set_port(20u64);
    let p = sa.port();
    let nz0 = if NonZeroU32::new(0u64).is_none() { 1u64 } else { 0u64 };
    let n = NonZeroU32::new_unchecked(8u64);
    let p2 = if n.is_power_of_two() { 2u64 } else { 0u64 };
    let added = n.checked_add(5u64).unwrap();
    let mn = NonZeroU32::MIN.get();
    is4 + p + nz0 + p2 + added + mn
}
