pub fn str_find_rfind_demo() -> u64 {
    let s = String::from("ab_cd_ab_ef");
    let pat = String::from("ab");
    let miss = String::from("zz");
    let f = s.find(&pat).unwrap();
    let rf = s.rfind(&pat).unwrap();
    let m = s.find(&miss).unwrap_or(99);
    f + rf + m
}

pub fn str_insert_str_demo() -> u64 {
    let mut s = String::from("helo");
    let ins = String::from("l_world");
    s.insert_str(2, &ins);
    let p = String::from("world");
    let idx = s.find(&p).unwrap();
    s.len() + idx
}
