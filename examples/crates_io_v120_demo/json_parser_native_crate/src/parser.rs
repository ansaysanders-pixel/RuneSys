// Submodule: src/parser.rs (loaded via `mod parser;`)

pub type JsonScore = u64;

pub struct ParseStats {
    pub keys: u64,
    pub arrays: u64,
    pub int_sum: i64,
    pub bools: u64,
    pub strings: u64,
}

impl ParseStats {
    pub const TAG: u64 = 200;

    pub fn new() -> Self {
        ParseStats {
            keys: 0,
            arrays: 0,
            int_sum: 0,
            bools: 0,
            strings: 0,
        }
    }

    pub fn tag_self(&self) -> JsonScore {
        Self::TAG
    }
}

pub fn parse_json_summary(data: &[u8]) -> ParseStats {
    let mut st = ParseStats::new();
    let mut p: usize = 0;
    let n = data.len();
    while p < n {
        p = crate::lexer::skip_ws(data, p);
        if p >= n {
            break;
        }
        let b = data[p];
        if b == b'"' {
            let end_p = crate::lexer::skip_string(data, p);
            let after = crate::lexer::skip_ws(data, end_p);
            if after < n && data[after] == b':' {
                st.keys = st.keys + 1;
                p = after + 1;
            } else {
                st.strings = st.strings + 1;
                p = end_p;
            }
        } else if b == b'[' {
            st.arrays = st.arrays + 1;
            p = p + 1;
        } else if b == b'-' || (b >= b'0' && b <= b'9') {
            let v = crate::lexer::read_int(data, p);
            st.int_sum = st.int_sum + v;
            p = crate::lexer::advance_int(data, p);
        } else if b == b't' && p + 3 < n {
            st.bools = st.bools + 1;
            p = p + 4;
        } else if b == b'f' && p + 4 < n {
            st.bools = st.bools + 1;
            p = p + 5;
        } else {
            p = p + 1;
        }
    }
    st
}
