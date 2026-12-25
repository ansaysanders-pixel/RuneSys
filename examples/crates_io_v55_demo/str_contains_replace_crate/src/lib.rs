pub fn str_contains_demo() -> u64 {
    let s = String::from("hello_rust_world");
    let p1 = String::from("rust");
    let p2 = String::from("zig");
    let p3 = String::from("");
    let a = if s.contains(&p1) { 10 } else { 0 };
    let b = if s.contains(&p2) { 100 } else { 1 };
    let c = if s.contains(&p3) { 2 } else { 0 };
    a + b + c
}

pub fn str_replace_demo() -> u64 {
    let s = String::from("aa_aa_aa");
    let from = String::from("aa");
    let to = String::from("xyz");
    let r_all = s.replace(&from, &to);
    let r_two = s.replacen(&from, &to, 2);
    let r_zero = s.replacen(&from, &to, 0);
    let has_xyz = if r_all.contains(&to) { 1 } else { 0 };
    let still_aa = if r_two.contains(&from) { 1 } else { 0 };
    let no_aa = if r_all.contains(&from) { 100 } else { 1 };
    r_all.len() + r_two.len() + r_zero.len() + has_xyz + still_aa + no_aa
}
