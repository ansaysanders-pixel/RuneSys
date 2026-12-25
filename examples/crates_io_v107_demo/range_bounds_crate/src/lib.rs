pub fn range_bounds_demo() -> u64 {
    let rf = RangeFrom::new(10u64);
    let rt = RangeTo::new(20u64);
    let rti = RangeToInclusive::new(20u64);
    let a = rf.start();
    let b = if rf.contains(10u64) { 5u64 } else { 0u64 };
    let c = if rf.contains(9u64) { 0u64 } else { 5u64 };
    let d = if rt.contains(19u64) { 5u64 } else { 0u64 };
    let e = if rt.contains(20u64) { 0u64 } else { 5u64 };
    let f = if rti.contains(20u64) { 6u64 } else { 0u64 };
    let g = if rti.contains(21u64) { 0u64 } else { 6u64 };
    a + b + c + d + e + f + g
}
