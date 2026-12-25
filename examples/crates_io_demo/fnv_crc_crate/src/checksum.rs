//! Adler-32 checksum submodule (standard RFC 1950 / adler2-compatible).

pub const ADLER_MOD: u32 = 65521;

pub fn adler32_slice(data: &[u8]) -> u32 {
    let mut a: u32 = 1;
    let mut b: u32 = 0;
    for &byte in data {
        a = (a + (byte as u32)) % ADLER_MOD;
        b = (b + a) % ADLER_MOD;
    }
    (b << 16) | a
}
