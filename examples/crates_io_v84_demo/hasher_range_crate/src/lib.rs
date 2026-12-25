use std::collections::hash_map::DefaultHasher;
use std::hash::Hasher;
use std::ops::{Range, RangeInclusive};

pub fn hasher_demo() -> u64 {
    let mut h1 = DefaultHasher::new();
    h1.write_u64(100);
    h1.write_u32(200);
    h1.write_u16(300);
    h1.write_u8(42);
    let mut h2 = DefaultHasher::new();
    h2.write_u64(100);
    h2.write_u32(200);
    h2.write_u16(300);
    h2.write_u8(42);
    let mut h3 = DefaultHasher::new();
    h3.write_usize(999);
    let f1 = h1.finish();
    let f2 = h2.finish();
    let f3 = h3.finish();
    let mut score = 0u64;
    if f1 == f2 { score = score + 10; }
    if f1 != f3 { score = score + 10; }
    score
}

pub fn range_demo() -> u64 {
    let r = Range::new(10, 20);
    let ri = RangeInclusive::new(10, 20);
    let re = Range::new(5, 5);
    let mut score = 0u64;
    if r.start() == 10 && r.end() == 20 { score = score + r.len(); }
    if r.contains(10) && r.contains(19) && !r.contains(20) && !r.is_empty() { score = score + 1; }
    if ri.contains(20) && !ri.is_empty() { score = score + ri.len(); }
    if re.is_empty() && re.len() == 0 { score = score + 0; }
    score
}
