use core::hash::Hasher;

#[derive(Default, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct PacketHeader {
    pub magic: u32,
    pub seq: u16,
    pub flags: u16,
}

#[derive(Default, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct Version(pub u32, pub u32);

pub fn derive_endian_demo() -> u64 {
    // 1. Named struct #[derive(Default, Clone, PartialEq, Eq, PartialOrd, Ord)]
    let h0 = PacketHeader::default();
    if h0.magic != 0 || h0.seq != 0 || h0.flags != 0 {
        return 401;
    }
    let h1 = PacketHeader { magic: 0x1234_5678, seq: 10, flags: 1 };
    let h1_copy = h1.clone();
    let h2 = PacketHeader { magic: 0x1234_5678, seq: 11, flags: 0 };
    if !(h1 == h1_copy) || (h1 != h1_copy) {
        return 402;
    }
    if !(h1 != h2) || (h1 == h2) {
        return 403;
    }
    if !(h1 < h2) || !(h1 <= h2) || !(h2 > h1) || !(h2 >= h1) || !(h1 <= h1_copy) || (h2 < h1) {
        return 404;
    }

    // 2. Tuple struct #[derive(Default, Clone, PartialEq, Eq, PartialOrd, Ord)]
    let v0 = Version::default();
    let v1 = Version(1, 2);
    let v1_copy = v1.clone();
    let v2 = Version(1, 3);
    let v3 = Version(2, 0);
    if v0 != Version(0, 0) || v1 != v1_copy || v1 == v2 {
        return 405;
    }
    if !(v1 < v2) || !(v2 < v3) || !(v3 > v1) || !(v1 <= v1_copy) {
        return 406;
    }

    // 3. Endian to_be_bytes / to_le_bytes / from_be_bytes / from_le_bytes (u16, u32, u64)
    let x16: u16 = 0x1234;
    let be16 = x16.to_be_bytes();
    let le16 = x16.to_le_bytes();
    if be16.len() != 2 || be16[0] != 0x12 || be16[1] != 0x34 || le16[0] != 0x34 || le16[1] != 0x12 {
        return 407;
    }
    if u16::from_be_bytes(be16) != 0x1234 || u16::from_le_bytes(le16) != 0x1234 {
        return 408;
    }

    let x32: u32 = 0x1234_5678;
    let be32 = x32.to_be_bytes();
    let le32 = x32.to_le_bytes();
    if be32.len() != 4 || u32::from_be_bytes(be32) != 0x1234_5678 || u32::from_le_bytes(le32) != 0x1234_5678 {
        return 409;
    }
    let arr32 = [0x12, 0x34, 0x56, 0x78];
    if u32::from_be_bytes(arr32) != 0x1234_5678 || u32::from_le_bytes(arr32) != 0x7856_3412 {
        return 410;
    }

    let x64: u64 = 0x0102_0304_0506_0708;
    let be64 = x64.to_be_bytes();
    let le64 = x64.to_le_bytes();
    if be64.len() != 8 || be64[0] != 0x01 || be64[7] != 0x08 || le64[0] != 0x08 || le64[7] != 0x01 {
        return 411;
    }
    if u64::from_be_bytes(be64) != x64 || u64::from_le_bytes(le64) != x64 {
        return 412;
    }

    // 4. Verify alongside unmodified crates.io adler2 & fnv
    if ::adler2::adler32_slice(b"Wikipedia") != 0x11E60398 {
        return 413;
    }
    let mut h = ::fnv::FnvHasher::default();
    h.write(b"foobar");
    if h.finish() != 0x85944171f73967e8 {
        return 414;
    }

    42
}
