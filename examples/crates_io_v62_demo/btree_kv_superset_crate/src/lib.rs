pub fn btree_first_last_kv_demo() -> u64 {
    let mut m = BTreeMap::new();
    let e_none = if m.first_key_value().is_none() { 5 } else { 0 };
    m.insert(30, 300);
    m.insert(10, 100);
    m.insert(20, 200);
    let f_some = if m.first_key_value().is_some() { 10 } else { 0 };
    let l_some = if m.last_key_value().is_some() { 20 } else { 0 };
    let fp = m.first_key_value().unwrap();
    let lp = m.last_key_value().unwrap();
    let ok_p = if fp != 0 && lp != 0 { 7 } else { 0 };
    e_none + f_some + l_some + ok_p
}

pub fn btree_superset_demo() -> u64 {
    let mut a = BTreeSet::new();
    a.insert(1);
    a.insert(2);
    a.insert(3);
    let mut b = BTreeSet::new();
    b.insert(1);
    b.insert(3);
    let mut c = BTreeSet::new();
    c.insert(1);
    c.insert(9);
    let r1 = if a.is_superset(&b) { 10 } else { 0 };
    let r2 = if a.is_superset(&c) { 100 } else { 1 };
    let r3 = if b.is_superset(&a) { 100 } else { 2 };
    r1 + r2 + r3
}
