use fnv::FnvHasher;

struct Record {
    id: u64,
    score: u64,
    tag: u64,
}

impl Record {
    fn reset_in_place(&mut self, new_id: u64, new_score: u64) {
        *self = Record {
            id: new_id,
            score: new_score,
            tag: 99,
        };
    }
}

fn fnv1a_bytes(data: &[u8]) -> u64 {
    let mut h = FnvHasher::default();
    h.write(data);
    h.finish()
}

pub fn fnv_adler_registry_demo() -> u64 {
    // 1. Real unmodified crates.io fnv-1.0.7 official FNV-1a 64-bit vectors
    if fnv1a_bytes(b"") != 0xcbf29ce484222325 {
        return 101;
    }
    if fnv1a_bytes(b"a") != 0xaf63dc4c8601ec8c {
        return 102;
    }
    if fnv1a_bytes(b"foobar") != 0x85944171f73967e8 {
        return 103;
    }
    if fnv1a_bytes(b"chongo was here!") != 0x858e2fa32a55e61d {
        return 104;
    }

    // 2. Streaming FnvHasher::with_key + incremental writes (exercises *self = FnvHasher(hash))
    let mut h = FnvHasher::default();
    h.write(b"foo");
    let mid = h.finish();
    let mut h2 = FnvHasher::with_key(mid);
    h2.write(b"bar");
    if h2.finish() != 0x85944171f73967e8 {
        return 105;
    }

    // 3. Raw byte string literal br#"..."# + second real crates.io crate adler2-2.0.1
    let a = adler2::adler32_slice(br#"Wikipedia"#);
    if a != 0x11E60398 {
        return 106;
    }

    // 4. Multi-field *self = ... in-place deref assignment + named-struct let destructuring
    let mut rec = Record {
        id: 1,
        score: 2,
        tag: 3,
    };
    rec.reset_in_place(15, 27);
    let Record { id, mut score, tag: t } = rec;
    if t != 99 {
        return 107;
    }
    score += id;
    // 15 + 27 = 42
    score
}
