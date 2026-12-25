use std::net::Ipv4Addr;

pub fn ipv4_classify_demo() -> u64 {
    let lo = Ipv4Addr::LOCALHOST;
    let priv_ip = Ipv4Addr::new(192, 168, 1, 10);
    let mcast = Ipv4Addr::new(224, 0, 0, 1);
    let ll = Ipv4Addr::new(169, 254, 1, 1);
    let bc = Ipv4Addr::BROADCAST;
    let mut score = 0;
    if lo.is_loopback() { score = score + 10; }
    if priv_ip.is_private() { score = score + 10; }
    if mcast.is_multicast() { score = score + 5; }
    if ll.is_link_local() { score = score + 5; }
    if bc.is_broadcast() { score = score + 5; }
    score
}

pub fn ipv4_bits_demo() -> u64 {
    let ip = Ipv4Addr::new(10, 0, 0, 7);
    let bits = ip.to_bits();
    let roundtrip = Ipv4Addr::from_bits(bits);
    let z = Ipv4Addr::UNSPECIFIED;
    // roundtrip.is_private()=true, z.is_unspecified()=true, bits & 255 == 7
    if roundtrip.is_private() && z.is_unspecified() { bits & 255 } else { 0 }
}