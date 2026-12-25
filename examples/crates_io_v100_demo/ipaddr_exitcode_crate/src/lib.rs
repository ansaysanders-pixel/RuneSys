pub fn ipaddr_exitcode_demo() -> u64 {
    let v4 = IpAddr::V4(2130706433u64);
    let v6 = IpAddr::V6(1u64);
    let a = if v4.is_ipv4() { 10u64 } else { 0u64 };
    let b = if v4.is_loopback() { 10u64 } else { 0u64 };
    let c = if v6.is_ipv6() { 10u64 } else { 0u64 };
    let d = if v6.is_loopback() { 5u64 } else { 0u64 };
    let ok = ExitCode::SUCCESS;
    let fail = ExitCode::FAILURE;
    let e = if ok.is_success() { 4u64 } else { 0u64 };
    let f = fail.code();
    let g = ExitCode::from(2u64).code();
    a + b + c + d + e + f + g
}
