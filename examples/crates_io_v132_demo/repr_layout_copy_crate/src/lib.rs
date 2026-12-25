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

#[repr(packed)]
pub struct Packed2 {
    pub x: u16,
    pub y: u64,
    pub z: u8,
}

#[derive(Copy, Clone, PartialEq, Eq)]
pub struct CopyVal {
    pub x: u32,
    pub y: u32,
}

pub struct OwnedVal {
    pub id: u64,
}

pub struct DropGuard {
    pub code: u64,
}

impl Drop for DropGuard {
    fn drop(&mut self) {}
}

const NET_HDR_SIZE: usize = core::mem::size_of::<NetHeader>();
const NET_HDR_ALIGN: usize = core::mem::align_of::<NetHeader>();
const PADDED_SIZE: usize = core::mem::size_of::<Padded>();
const PADDED_ALIGN: usize = core::mem::align_of::<Padded>();
const PACKED_SIZE: usize = core::mem::size_of::<Packed>();
const PACKED_ALIGN: usize = core::mem::align_of::<Packed>();
const PACKED2_SIZE: usize = core::mem::size_of::<Packed2>();
const PACKED2_ALIGN: usize = core::mem::align_of::<Packed2>();

pub fn repr_layout_copy_demo() -> u64 {
    // 1. Compile-time const #[repr(C)] & #[repr(packed)] layout checks
    if NET_HDR_SIZE != 16 || NET_HDR_ALIGN != 8 {
        return 101;
    }
    if PADDED_SIZE != 12 || PADDED_ALIGN != 4 {
        return 102;
    }
    if PACKED_SIZE != 6 || PACKED_ALIGN != 1 {
        return 103;
    }
    if PACKED2_SIZE != 11 || PACKED2_ALIGN != 1 {
        return 104;
    }

    // 2. Runtime core::mem::size_of / align_of checks
    if core::mem::size_of::<NetHeader>() != 16 || core::mem::align_of::<NetHeader>() != 8 {
        return 105;
    }
    if core::mem::size_of::<Padded>() != 12 || core::mem::align_of::<Padded>() != 4 {
        return 106;
    }
    if core::mem::size_of::<Packed>() != 6 || core::mem::align_of::<Packed>() != 1 {
        return 107;
    }
    if core::mem::size_of::<Packed2>() != 11 || core::mem::align_of::<Packed2>() != 1 {
        return 108;
    }

    // 3. Ownership / Copy / Drop analysis via core::mem::needs_drop::<T>()
    if core::mem::needs_drop::<u64>() {
        return 109;
    }
    if core::mem::needs_drop::<CopyVal>() {
        return 110;
    }
    if !core::mem::needs_drop::<OwnedVal>() {
        return 111;
    }
    if !core::mem::needs_drop::<DropGuard>() {
        return 112;
    }

    // 4. Construct and verify struct values
    let hdr = NetHeader {
        tag: 1,
        flags: 2,
        len: 300,
        id: 4000,
        ts: 50000,
    };
    if hdr.len != 300 || hdr.ts != 50000 {
        return 113;
    }
    let cv = CopyVal { x: 10, y: 20 };
    if cv.x + cv.y != 30 {
        return 114;
    }

    // 5. Unmodified crates.io adler2 + fnv regression check
    let a = adler2::adler32_slice(b"Wikipedia");
    if a != 0x11E60398 {
        return 115;
    }
    let mut h = fnv::FnvHasher::default();
    h.write(b"foobar");
    if h.finish() != 0x85944171f73967e8 {
        return 116;
    }

    42
}
