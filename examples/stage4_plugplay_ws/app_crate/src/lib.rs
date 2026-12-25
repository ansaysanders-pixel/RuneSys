use dep_core_crate::*;

#[derive(Default, PartialEq)]
pub struct Packet {
    tag: u64,
    val: u64,
}

const_sum!(APP_DELTA = 3, 4, 3);

#[trace_fn]
pub fn app_entry(data: &[u8]) -> u64 {
    let d = dep_score();
    let p = Packet_default_sum(APP_DELTA, 0);
    let eq = Packet_eq_pair(d, d);
    if eq == 1 {
        d + p
    } else {
        1
    }
}
