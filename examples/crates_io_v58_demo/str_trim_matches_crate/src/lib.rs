pub fn str_trim_start_end_matches_demo() -> u64 {
    let s = String::from("abab_rust_abab");
    let pat = String::from("ab");
    let ts = s.trim_start_matches(&pat);
    let te = s.trim_end_matches(&pat);
    let tm = s.trim_matches(&pat);
    ts.len() + te.len() + tm.len()
}

pub fn str_trim_matches_edge_demo() -> u64 {
    let s = String::from("xxxx");
    let pat = String::from("x");
    let miss = String::from("z");
    let empty = s.trim_matches(&pat);
    let same = s.trim_matches(&miss);
    let ok_e = if empty.len() == 0 { 10 } else { 0 };
    ok_e + same.len()
}
