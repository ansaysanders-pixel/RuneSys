mod algo;

pub struct Adler32 {
    a: u16,
    b: u16,
}

impl Adler32 {
    pub fn new() -> Self {
        Self { a: 1, b: 0 }
    }

    pub fn from_checksum(checksum: u32) -> Self {
        Self {
            a: (checksum & 0xFFFF) as u16,
            b: (checksum >> 16) as u16,
        }
    }

    pub fn checksum(&self) -> u32 {
        ((self.b as u32) << 16) | (self.a as u32)
    }

    pub fn write_slice(&mut self, slice: &[u8]) {
        self.compute(slice);
    }
}

pub fn adler32_slice(data: &[u8]) -> u32 {
    let mut h = Adler32::new();
    h.write_slice(data);
    h.checksum()
}

pub fn adler32_scalar_ref(data: &[u8]) -> u32 {
    let mut a: u32 = 1;
    let mut b: u32 = 0;
    for &byte in data.iter() {
        a = (a + (byte as u32)) % 65521;
        b = (b + a) % 65521;
    }
    (b << 16) | a
}

pub fn adler32_split_check(data: &[u8], mid: usize) -> u32 {
    let (head, tail) = data.split_at(mid);
    let mut h = Adler32::new();
    h.write_slice(head);
    h.write_slice(tail);
    h.checksum()
}

pub fn adler2_native_demo() -> u64 {
    let wiki = "Wikipedia";
    let c1 = adler32_slice(wiki.as_bytes());
    if c1 != 0x11e60398 {
        return 101;
    }

    let mut h2 = Adler32::new();
    h2.write_slice("Wiki".as_bytes());
    let mid_sum = h2.checksum();
    h2.write_slice("pedia".as_bytes());
    if h2.checksum() != 0x11e60398 {
        return 102;
    }

    let mut h3 = Adler32::from_checksum(mid_sum);
    h3.write_slice("pedia".as_bytes());
    if h3.checksum() != 0x11e60398 {
        return 103;
    }

    let c_split = adler32_split_check(wiki.as_bytes(), 4);
    if c_split != 0x11e60398 {
        return 104;
    }

    let long_s = "0123456789abcdefXYZ";
    let c_fast = adler32_slice(long_s.as_bytes());
    let c_ref = adler32_scalar_ref(long_s.as_bytes());
    if c_fast != c_ref {
        return 105;
    }

    42
}
