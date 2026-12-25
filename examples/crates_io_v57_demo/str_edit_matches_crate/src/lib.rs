pub fn str_insert_remove_demo() -> u64 {
    let mut s = String::from("ac");
    s.insert(1, 98);
    let ch = s.remove(1);
    ch + s.len()
}

pub fn str_remove_matches_demo() -> u64 {
    let mut s = String::from("ab_cd_ab_ef_ab");
    let pat = String::from("ab");
    s.remove_matches(&pat);
    let gone = if s.contains(&pat) { 100 } else { 1 };
    s.len() + gone
}
