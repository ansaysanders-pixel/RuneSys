use core::hash::Hasher;

#[repr(C)]
pub struct NetHeader {
    pub tag: u8,
    pub flags: u8,
    pub len: u16,
    pub id: u32,
    pub ts: u64,
}

#[repr(C)]
pub struct Padded {
    pub a: u8,
    pub b: u32,
    pub c: u8,
}

#[repr(C, packed)]
pub struct Packed {
    pub a: u8,
    pub b: u32,
    pub c: u8,
}

#[derive(Default, Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub struct Key {
    pub a: u32,
    pub b: u32,
}

#[derive(Default, Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub struct Pair(pub u32, pub u32);

const OFF_HDR_LEN: usize = core::mem::offset_of!(NetHeader, len);
const OFF_HDR_ID: usize = core::mem::offset_of!(NetHeader, id);
const OFF_HDR_TS: usize = core::mem::offset_of!(NetHeader, ts);
const OFF_PAD_B: usize = core::mem::offset_of!(Padded, b);
const OFF_PAD_C: usize = core::mem::offset_of!(Padded, c);
const OFF_PACK_B: usize = core::mem::offset_of!(Packed, b);
const OFF_PACK_C: usize = core::mem::offset_of!(Packed, c);

pub fn offset_derive_hash_demo() -> u64 {
    // 1. Compile-time offset_of! verification against x86_64 MSVC C-ABI
    if OFF_HDR_LEN != 2 || OFF_HDR_ID != 4 || OFF_HDR_TS != 8 {
        return 101;
    }
    if OFF_PAD_B != 4 || OFF_PAD_C != 8 {
        return 102;
    }
    if OFF_PACK_B != 1 || OFF_PACK_C != 5 {
        return 103;
    }

    // 2. Runtime offset_of! verification
    if core::mem::offset_of!(NetHeader, ts) != 8 {
        return 104;
    }
    if core::mem::offset_of!(Padded, b) != 4 || core::mem::offset_of!(Padded, c) != 8 {
        return 105;
    }
    if core::mem::offset_of!(Packed, b) != 1 || core::mem::offset_of!(Packed, c) != 5 {
        return 106;
    }

    // 3. #[derive(Hash, Debug)] on named struct
    let k1 = Key { a: 7, b: 13 };
    let k2 = Key { a: 7, b: 13 };
    let k3 = Key { a: 7, b: 14 };
    let mut h1 = fnv::FnvHasher::default();
    let mut h2 = fnv::FnvHasher::default();
    let mut h3 = fnv::FnvHasher::default();
    k1.hash(&mut h1);
    k2.hash(&mut h2);
    k3.hash(&mut h3);
    if h1.finish() != h2.finish() {
        return 107;
    }
    if h1.finish() == h3.finish() {
        return 108;
    }
    if k1.fmt_debug() != 2 {
        return 109;
    }

    // 4. #[derive(Hash, Debug)] on tuple struct
    let p1 = Pair(11, 22);
    let p2 = Pair(11, 22);
    let mut ph1 = fnv::FnvHasher::default();
    let mut ph2 = fnv::FnvHasher::default();
    p1.hash(&mut ph1);
    p2.hash(&mut ph2);
    if ph1.finish() != ph2.finish() || p1.fmt_debug() != 2 {
        return 110;
    }

    // 5. Unmodified crates.io adler2 + fnv regression check
    let a = adler2::adler32_slice(b"Wikipedia");
    if a != 0x11E60398 {
        return 111;
    }
    let mut h = fnv::FnvHasher::default();
    h.write(b"foobar");
    if h.finish() != 0x85944171f73967e8 {
        return 112;
    }

    42
}
