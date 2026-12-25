use std::net::{Ipv6Addr, SocketAddrV6};
use std::pin::Pin;

pub fn socketv6_demo() -> u64 {
    let mut sa = SocketAddrV6::new(Ipv6Addr::LOCALHOST, 8080, 10, 2);
    let mut score = 0u64;
    if sa.ip().is_loopback() { score = score + 5; }
    if sa.port() == 8080 { score = score + 5; }
    sa.set_port(443);
    sa.set_flowinfo(20);
    sa.set_scope_id(4);
    if sa.port() == 443 && sa.flowinfo() == 20 && sa.scope_id() == 4 { score = score + 12; }
    score
}

pub fn pin_demo() -> u64 {
    let p = Pin::new(15);
    let r = p.get_ref();
    let inner = Pin::into_inner(p);
    if r == 15 && inner == 15 { 20 } else { 0 }
}
