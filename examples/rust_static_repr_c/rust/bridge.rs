#[repr(C)]
pub struct Packet {
    pub tag: u8,    // offset 0
    pub val: u64,   // offset 8 (7 bytes padding)
    pub flags: u16, // offset 16 (6 bytes tail padding -> size 24)
}

#[no_mangle]
pub unsafe extern "system" fn rs_mutate_packet(p: *mut Packet, expected_sz: u64) -> u64 {
    if p.is_null() || expected_sz != std::mem::size_of::<Packet>() as u64 {
        return 0;
    }
    let pkt = &mut *p;
    if pkt.tag != 7 || pkt.val != 100 || pkt.flags != 3 {
        return 0;
    }
    pkt.tag = 9;
    pkt.val = 30;
    pkt.flags = 12;
    1
}
