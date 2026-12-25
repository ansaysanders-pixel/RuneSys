use std::fmt::Alignment;
use std::io::{Cursor, SeekFrom};

pub fn seek_demo() -> u64 {
    let mut c = Cursor::new(100);
    let s1 = SeekFrom::Start(12);
    let s2 = SeekFrom::Current(8);
    let s3 = SeekFrom::End(0);
    let p1 = c.seek(s1).unwrap();
    let p2 = c.seek(s2).unwrap();
    if p1 == 12 && s1.is_start() && s2.is_current() && s3.is_end() {
        p2 + 2
    } else {
        0
    }
}

pub fn align_demo() -> u64 {
    let l = Alignment::Left;
    let r = Alignment::Right;
    let c = Alignment::Center;
    if l == 0 && r == 1 && c == 2 { 20 } else { 0 }
}
