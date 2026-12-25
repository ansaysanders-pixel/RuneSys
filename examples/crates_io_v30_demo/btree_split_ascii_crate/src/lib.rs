use std::collections::{BTreeMap, BTreeSet};

pub fn btree_split_v30_test() -> u64 {
    let mut m: BTreeMap<u64, u64> = BTreeMap::new();
    m.insert(10, 100);
    m.insert(20, 200);
    m.insert(30, 300);
    m.insert(40, 400);
    let m2 = m.split_off(25);

    let mut s: BTreeSet<u64> = BTreeSet::new();
    s.insert(5);
    s.insert(15);
    s.insert(25);
    s.insert(35);
    let s2 = s.split_off(20);

    let mut score: u64 = m.len() * 10 + m2.len();
    if m2.contains_key(30) { score += 10; }
    if m.contains_key(30) { score += 1; }
    score += s.len() * 10 + s2.len();
    if s2.contains(25) { score += 20; }
    if s.contains(25) { score += 1; }
    score
}

pub fn ascii_v30_test() -> u64 {
    let mut score: u64 = 0;
    let d: u64 = 55;
    if d.is_ascii_digit() { score += 10; }
    if d.is_ascii_alphanumeric() { score += 10; }
    if d.is_ascii_hexdigit() { score += 10; }

    let a: u64 = 65;
    if a.is_ascii_alphabetic() { score += 10; }
    if a.is_ascii_hexdigit() { score += 10; }
    if a.to_ascii_lowercase() == 97 { score += 10; }

    let z: u64 = 122;
    if z.to_ascii_uppercase() == 90 { score += 10; }
    if z.is_ascii_hexdigit() { score += 1; }

    let sp: u64 = 32;
    if sp.is_ascii_whitespace() { score += 10; }
    if sp.is_ascii_alphanumeric() { score += 1; }

    let tab: u64 = 9;
    if tab.is_ascii_whitespace() { score += 5; }
    score
}
