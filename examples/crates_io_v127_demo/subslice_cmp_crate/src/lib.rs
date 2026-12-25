use core::hash::Hasher;

fn check_protocol_frame(frame: &[u8]) -> u64 {
    // 1. Generalized starts_with / ends_with with byte string literals
    if !frame.starts_with(b"HTTP/") {
        return 101;
    }
    if !frame.ends_with(b"/foobar") {
        return 102;
    }
    if frame.starts_with(b"SMTP/") {
        return 103;
    }

    // 2. Zero-copy range sub-slicing: [..b], [..=b], [a..b], [a..=b], [a..], [..]
    let proto_ex: &[u8] = &frame[..4];
    let proto_inc: &[u8] = &frame[..=3];
    if proto_ex != b"HTTP" {
        return 104;
    }
    if proto_ex != proto_inc {
        return 105;
    }
    if &frame[..4] == b"SMTP" {
        return 106;
    }
    if &frame[..] != frame {
        return 107;
    }

    // 3. Pass zero-copy sub-slices directly to unmodified crates.io adler2 (2.0.1)
    let c1: u32 = adler2::adler32_slice(&frame[5..14]);
    if c1 != 0x11E60398 {
        return 108;
    }
    let c2: u32 = adler2::adler32_slice(&frame[5..=13]);
    if c2 != 0x11E60398 {
        return 109;
    }

    // 4. Pass open-end sub-slice directly to unmodified crates.io fnv (1.0.7)
    let mut h = fnv::FnvHasher::default();
    h.write(&frame[15..]);
    if h.finish() != 0x85944171f73967e8 {
        return 110;
    }

    // 5. Chained sub-slicing & __SliceVal methods (len, starts_with, ends_with, indexing)
    let body: &[u8] = &frame[5..];
    if !body.starts_with(b"Wikipedia") || !body.ends_with(b"foobar") {
        return 111;
    }
    if (&body[..9]) != b"Wikipedia" || (&body[10..]) != b"foobar" {
        return 112;
    }
    if (&frame[..4]).len() != 4 || (&frame[..4])[0] != 72 {
        return 113;
    }

    42
}

pub fn subslice_cmp_demo() -> u64 {
    check_protocol_frame(b"HTTP/Wikipedia/foobar")
}
