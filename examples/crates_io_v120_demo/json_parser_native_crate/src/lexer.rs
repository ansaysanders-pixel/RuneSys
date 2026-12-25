// Submodule: src/lexer.rs (loaded via `mod lexer;`)

pub struct Scanner {
    pub pos: usize,
    pub tokens: u64,
}

impl Scanner {
    pub const MAX_LEN: u64 = 4096;
    pub const TAG: u64 = 100;

    pub fn new() -> Self {
        Scanner { pos: 0, tokens: 0 }
    }

    pub fn max_allowed(&self) -> u64 {
        Self::MAX_LEN
    }
}

pub fn is_ws(b: u8) -> bool {
    b == b' ' || b == b'\n' || b == b'\r' || b == b'\t'
}

pub fn skip_ws(data: &[u8], start: usize) -> usize {
    let mut p = start;
    while p < data.len() && is_ws(data[p]) {
        p = p + 1;
    }
    p
}

pub fn skip_string(data: &[u8], start: usize) -> usize {
    let mut p = start + 1;
    while p < data.len() {
        let b = data[p];
        if b == b'\\' {
            p = p + 2;
        } else if b == b'"' {
            return p + 1;
        } else {
            p = p + 1;
        }
    }
    p
}

pub fn read_int(data: &[u8], start: usize) -> i64 {
    let mut p = start;
    let mut neg: bool = false;
    if p < data.len() && data[p] == b'-' {
        neg = true;
        p = p + 1;
    }
    let mut val: i64 = 0;
    while p < data.len() && data[p] >= b'0' && data[p] <= b'9' {
        let d = (data[p] - b'0') as i64;
        val = val * 10 + d;
        p = p + 1;
    }
    if neg {
        0 - val
    } else {
        val
    }
}

pub fn advance_int(data: &[u8], start: usize) -> usize {
    let mut p = start;
    if p < data.len() && data[p] == b'-' {
        p = p + 1;
    }
    while p < data.len() && data[p] >= b'0' && data[p] <= b'9' {
        p = p + 1;
    }
    p
}
