pub fn str_trim_sides_demo() -> u64 {
    let s = String::from("  abc  ");
    let ts = s.trim_start();
    let te = s.trim_end();
    let tb = s.trim();
    ts.len() + te.len() + tb.len()
}

pub fn str_split_at_demo() -> u64 {
    let s = String::from("runesys_lang");
    let pair = s.split_at(7);
    let ok_p = if pair.0 != 0 && pair.1 != 0 { 25 } else { 0 };
    ok_p + s.len()
}
