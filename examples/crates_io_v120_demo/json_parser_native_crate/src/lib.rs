// Compiler Core Milestone 9 (v120.0):
// Multi-file module tree (mod lexer; mod parser;), cross-module qualified paths,
// use ... as ... & type aliasing, associated constants (Self::CONST / Type::CONST),
// and zero-stub native JSON tokenizer/parser.

mod lexer;
mod parser;

use crate::lexer::Scanner as JsonScanner;
use crate::parser::ParseStats as Stats;

pub fn json_parser_native_demo() -> u64 {
    // 1. use ... as ... alias + Self::MAX_LEN associated constant
    let sc = JsonScanner::new();
    if sc.max_allowed() != 4096 {
        return 1;
    }

    // 2. Associated constant isolation across structs (Scanner::TAG vs ParseStats::TAG)
    if Scanner::TAG != 100 {
        return 2;
    }
    if ParseStats::TAG != 200 {
        return 3;
    }
    let empty_st = Stats::new();
    if empty_st.tag_self() != 200 {
        return 4;
    }
    if crate::lexer::Scanner::MAX_LEN != 4096 {
        return 5;
    }

    // 3. Multi-file cross-module JSON parsing on real JSON payload
    let json = b"{\"name\":\"RuneSys\",\"ver\":120,\"ok\":true,\"nums\":[10,-4,36]}";
    let res = crate::parser::parse_json_summary(json);
    if res.keys != 4 {
        return 6;
    }
    if res.strings != 1 {
        return 7;
    }
    if res.bools != 1 {
        return 8;
    }
    if res.arrays != 1 {
        return 9;
    }
    if res.int_sum != 162 {
        return 10;
    }

    42
}
