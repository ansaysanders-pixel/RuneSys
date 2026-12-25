// Compiler Core Milestone 7 (v118.0):
// 1. Trait Object Dynamic Dispatch (&dyn Trait, Box<dyn Trait>, as &dyn Trait, unsized coercion)
// 2. Zero-stub native crc32fast (IEEE 802.3 256-entry lookup-table CRC-32)
// 3. Zero-stub native base64 (RFC 4648 standard encoder/decoder)

const BASE64_TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

pub trait Scorer {
    fn score(&self, x: u64) -> u64;
    fn tag(&self) -> u64;
}

pub struct Linear {
    pub slope: u64,
    pub bias: u64,
}

impl Scorer for Linear {
    fn score(&self, x: u64) -> u64 {
        self.slope * x + self.bias
    }
    fn tag(&self) -> u64 {
        1
    }
}

pub struct Quadratic {
    pub scale: u64,
}

impl Scorer for Quadratic {
    fn score(&self, x: u64) -> u64 {
        self.scale * x * x
    }
    fn tag(&self) -> u64 {
        2
    }
}

pub fn combine_dyn(a: &dyn Scorer, b: &dyn Scorer, x: u64) -> u64 {
    a.score(x) + b.score(x) + a.tag() * 10 + b.tag()
}

pub fn crc32_ieee(data: &[u8]) -> u32 {
    let mut table: Vec<u32> = Vec::new();
    let mut i: u32 = 0;
    while i < 256 {
        let mut c: u32 = i;
        let mut k: u32 = 0;
        while k < 8 {
            if (c & 1) != 0 {
                c = 0xedb88320 ^ (c >> 1);
            } else {
                c = c >> 1;
            }
            k = k + 1;
        }
        table.push(c & 0xffffffff);
        i = i + 1;
    }

    let mut crc: u32 = 0xffffffff;
    let mut idx: usize = 0;
    let n = data.len();
    while idx < n {
        let b = data[idx] as u32;
        let ti = ((crc ^ b) & 0xff) as usize;
        crc = table[ti] ^ (crc >> 8);
        idx = idx + 1;
    }
    (crc ^ 0xffffffff) & 0xffffffff
}

pub fn b64_val(b: u8) -> u8 {
    match b {
        b'A'..=b'Z' => b - b'A',
        b'a'..=b'z' => b - b'a' + 26,
        b'0'..=b'9' => b - b'0' + 52,
        b'+' => 62,
        b'/' => 63,
        _ => 255,
    }
}

pub fn verify_base64_roundtrip(input: &[u8]) -> u64 {
    let mut enc: Vec<u8> = Vec::new();
    let n = input.len();
    let mut i: usize = 0;
    while i < n {
        let b0 = input[i] as u32;
        let has1 = i + 1 < n;
        let has2 = i + 2 < n;
        let b1 = if has1 { input[i + 1] as u32 } else { 0 };
        let b2 = if has2 { input[i + 2] as u32 } else { 0 };
        let triple = (b0 << 16) | (b1 << 8) | b2;

        enc.push(BASE64_TABLE[((triple >> 18) & 0x3f) as usize]);
        enc.push(BASE64_TABLE[((triple >> 12) & 0x3f) as usize]);
        if has1 {
            enc.push(BASE64_TABLE[((triple >> 6) & 0x3f) as usize]);
        } else {
            enc.push(b'=');
        }
        if has2 {
            enc.push(BASE64_TABLE[(triple & 0x3f) as usize]);
        } else {
            enc.push(b'=');
        }
        i = i + 3;
    }

    // For "RuneSys" (7 bytes), standard Base64 is "UnVuZVN5cw==" (12 bytes)
    if enc.len() != 12 {
        return 1;
    }
    if enc[0] != b'U' || enc[1] != b'n' || enc[10] != b'=' || enc[11] != b'=' {
        return 2;
    }

    // Decode back and verify exact byte-for-byte match
    let mut dec: Vec<u8> = Vec::new();
    let mut j: usize = 0;
    while j < enc.len() {
        let c0 = enc[j];
        let c1 = enc[j + 1];
        let c2 = enc[j + 2];
        let c3 = enc[j + 3];
        let v0 = b64_val(c0) as u32;
        let v1 = b64_val(c1) as u32;
        let v2 = if c2 == b'=' { 0 } else { b64_val(c2) as u32 };
        let v3 = if c3 == b'=' { 0 } else { b64_val(c3) as u32 };
        let triple = (v0 << 18) | (v1 << 12) | (v2 << 6) | v3;
        dec.push(((triple >> 16) & 0xff) as u8);
        if c2 != b'=' {
            dec.push(((triple >> 8) & 0xff) as u8);
        }
        if c3 != b'=' {
            dec.push((triple & 0xff) as u8);
        }
        j = j + 4;
    }

    if dec.len() != n {
        return 3;
    }
    let mut k: usize = 0;
    while k < n {
        if dec[k] != input[k] {
            return 4;
        }
        k = k + 1;
    }
    0
}

pub fn dyn_crc32_base64_demo() -> u64 {
    // 1. Trait Object Dynamic Dispatch (&dyn Scorer, Box<dyn Scorer>, reassignment, cast)
    let lin = Linear { slope: 3, bias: 2 };
    let quad = Quadratic { scale: 4 };

    // Automatic unsized coercion at polymorphic function call site
    if combine_dyn(&lin, &quad, 5) != 129 {
        return 1;
    }

    // Mutable &dyn Trait binding + runtime reassignment across concrete types
    let mut obj: &dyn Scorer = &lin;
    if obj.score(4) != 14 {
        return 2;
    }
    obj = &quad;
    if obj.score(4) != 64 {
        return 3;
    }

    // Box<dyn Trait> heap trait object
    let boxed: Box<dyn Scorer> = Box::new(Quadratic { scale: 2 });
    if boxed.score(6) != 72 {
        return 4;
    }

    // Explicit `as &dyn Trait` cast
    let casted = &lin as &dyn Scorer;
    if casted.score(10) != 32 {
        return 5;
    }

    // 2. Real crc32fast IEEE 802.3 CRC-32 standard vectors
    if crc32_ieee(b"123456789") != 0xcbf43926 {
        return 6;
    }
    if crc32_ieee(b"RuneSys") != 0x0138075f {
        return 7;
    }

    // 3. Real base64 RFC 4648 encode + decode roundtrip
    if verify_base64_roundtrip(b"RuneSys") != 0 {
        return 8;
    }

    42
}
