use std::io::{Cursor, Error, ErrorKind};

pub fn io_err_demo() -> u64 {
    let e1 = Error::new(ErrorKind::NotFound, 2);
    let e2 = Error::from(ErrorKind::TimedOut);
    let e3 = Error::from_raw_os_error(5);
    if e1.kind() == ErrorKind::NotFound
        && e1.raw_os_error().unwrap() == 2
        && e2.kind() == ErrorKind::TimedOut
        && e2.raw_os_error().is_none()
        && e3.raw_os_error().unwrap() == 5
    {
        20
    } else {
        0
    }
}

pub fn cursor_demo() -> u64 {
    let mut c = Cursor::new(10);
    let mut score = 0u64;
    if c.position() == 0 { score = score + 2; }
    c.set_position(10);
    score = score + c.position() + c.into_inner();
    score
}
