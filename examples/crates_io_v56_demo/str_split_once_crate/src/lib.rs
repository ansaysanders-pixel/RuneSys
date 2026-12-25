pub fn str_split_once_demo() -> u64 {
    let s = String::from("a=b=c");
    let sep = String::from("=");
    let miss = String::from("::");
    let f_some = if s.split_once(&sep).is_some() { 10 } else { 0 };
    let r_some = if s.rsplit_once(&sep).is_some() { 20 } else { 0 };
    let m_none = if s.split_once(&miss).is_none() { 5 } else { 0 };
    let p = s.split_once(&sep).unwrap();
    let ok_p = if p != 0 { 7 } else { 0 };
    f_some + r_some + m_none + ok_p
}

pub fn str_char_boundary_demo() -> u64 {
    let s = String::from("rust");
    let b0 = if s.is_char_boundary(0) { 1 } else { 0 };
    let b2 = if s.is_char_boundary(2) { 2 } else { 0 };
    let b4 = if s.is_char_boundary(4) { 4 } else { 0 };
    let b5 = if s.is_char_boundary(5) { 100 } else { 8 };
    b0 + b2 + b4 + b5
}
