use std::net::{Ipv4Addr, SocketAddrV4};
use std::alloc::Layout;

pub fn socket_addr_demo() -> u64 {
    let mut sa = SocketAddrV4::new(Ipv4Addr::LOCALHOST, 8080);
    sa.set_port(10);
    // sa.ip().is_loopback()=true, sa.port()=10 -> 10
    if sa.ip().is_loopback() { sa.port() } else { 0 }
}

pub fn layout_pad_demo() -> u64 {
    let l = Layout::from_size_align(20, 8).unwrap();
    let padded = l.pad_to_align();
    // padded.size()=24, padded.align()=8 -> 24 + 8 = 32
    padded.size() + padded.align()
}