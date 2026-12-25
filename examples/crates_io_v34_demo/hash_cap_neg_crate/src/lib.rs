use std::collections::{HashMap, HashSet};

pub fn test_hash_cap(n: u64) -> u64 {
    let mut hs: HashSet<u64> = HashSet::new();
    hs.insert(n);
    hs.insert(n + 10);
    let c1 = hs.capacity();

    let mut hm: HashMap<u64, u64> = HashMap::new();
    hm.insert(5, 30);
    let c2 = hm.capacity();

    let b1 = if c1 >= 16 { 20 } else { 0 };
    let b2 = if c2 >= 16 { 30 } else { 0 };
    let v = hm.get(5).unwrap_or(0);
    b1 + b2 + v + hs.len() + hm.len()
}

pub fn test_u64_neg_strict(a: u64, b: u64) -> u64 {
    let q = a.strict_div_euclid(b);
    let r = a.strict_rem_euclid(b);
    let z: u64 = 0;
    let five: u64 = 5;
    let wn0 = z.wrapping_neg();
    let z_ok = if wn0 == 0 { 10 } else { 0 };
    let wn5 = five.wrapping_neg().wrapping_neg();
    let cn0 = if z.checked_neg().is_some() { 20 } else { 0 };
    let cn1 = if five.checked_neg().is_none() { 30 } else { 0 };
    q + r + z_ok + wn5 + cn0 + cn1
}
