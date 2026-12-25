use std::net::Ipv6Addr;

pub fn ipv6_demo() -> u64 {
    let lo = Ipv6Addr::LOCALHOST;
    let un = Ipv6Addr::UNSPECIFIED;
    let mc = Ipv6Addr::new(0xff02, 0, 0, 0, 0, 0, 0, 1);
    let ul = Ipv6Addr::new(0xfd00, 0, 0, 0, 0, 0, 0, 1);
    let ll = Ipv6Addr::new(0xfe80, 0, 0, 0, 0, 0, 0, 1);
    let mut score = 0u64;
    if lo.is_loopback() && !lo.is_unspecified() { score = score + 4; }
    if un.is_unspecified() && !un.is_loopback() { score = score + 4; }
    if mc.is_multicast() { score = score + 4; }
    if ul.is_unique_local() { score = score + 4; }
    if ll.is_unicast_link_local() { score = score + 4; }
    score
}

pub fn char_demo() -> u64 {
    let c_a = char::from_u32(97).unwrap();
    let c_up = c_a.to_ascii_uppercase();
    let c_dn = c_up.to_ascii_lowercase();
    let d_hex = char::from_digit(15, 16).unwrap();
    let val = d_hex.to_digit(16).unwrap();
    let emoji = char::from_u32(0x1F600).unwrap();
    let mut score = val;
    if c_a.is_ascii() && c_up == 65 && c_dn == 97 { score = score + 1; }
    score = score + c_a.len_utf8() + emoji.len_utf8() + emoji.len_utf16();
    score
}
