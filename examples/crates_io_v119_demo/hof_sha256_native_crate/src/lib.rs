// Compiler Core Milestone 8 (v119.0):
// 1. First-class function pointers (fn(u64)->u64, fn(u64,u64)->u64) + reassignment
// 2. Higher-order impl Fn / impl FnMut functions with capturing & mutating closures
// 3. Zero-stub native FIPS 180-4 SHA-256 (64-round compression + const K[64])

const SHA256_K: [u32; 64] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

pub fn add_u64(a: u64, b: u64) -> u64 {
    a + b
}

pub fn mul_u64(a: u64, b: u64) -> u64 {
    a * b
}

pub fn double_u64(x: u64) -> u64 {
    x * 2
}

pub fn apply_twice(x: u64, f: impl Fn(u64) -> u64) -> u64 {
    f(f(x))
}

pub fn for_each_byte(data: &[u8], f: impl FnMut(u64)) -> u64 {
    let mut i: usize = 0;
    while i < data.len() {
        f(data[i] as u64);
        i = i + 1;
    }
    data.len() as u64
}

pub fn rotr32(x: u32, n: u32) -> u32 {
    let v = x & 0xffffffff;
    ((v >> n) | (v << (32 - n))) & 0xffffffff
}

pub struct Sha256Digest {
    pub h0: u32,
    pub h7: u32,
}

pub fn sha256_short(msg: &[u8]) -> Sha256Digest {
    // Pad message (< 55 bytes) into a single 64-byte (16 x u32) FIPS 180-4 block
    let mut block: Vec<u8> = Vec::new();
    let n = msg.len();
    let mut i: usize = 0;
    while i < n {
        block.push(msg[i]);
        i = i + 1;
    }
    block.push(0x80);
    while block.len() < 56 {
        block.push(0);
    }
    let bit_len = (n as u64) * 8;
    let mut bshift: u64 = 56;
    let mut k: usize = 0;
    while k < 8 {
        block.push(((bit_len >> bshift) & 0xff) as u8);
        if bshift >= 8 {
            bshift = bshift - 8;
        }
        k = k + 1;
    }

    let mut w: Vec<u32> = Vec::new();
    let mut wi: usize = 0;
    while wi < 16 {
        let base = wi * 4;
        let word = ((block[base] as u32) << 24)
            | ((block[base + 1] as u32) << 16)
            | ((block[base + 2] as u32) << 8)
            | (block[base + 3] as u32);
        w.push(word & 0xffffffff);
        wi = wi + 1;
    }
    while wi < 64 {
        let w15 = w[wi - 15];
        let w2 = w[wi - 2];
        let s0 = rotr32(w15, 7) ^ rotr32(w15, 18) ^ (w15 >> 3);
        let s1 = rotr32(w2, 17) ^ rotr32(w2, 19) ^ (w2 >> 10);
        let nw = (w[wi - 16] + s0 + w[wi - 7] + s1) & 0xffffffff;
        w.push(nw);
        wi = wi + 1;
    }

    let mut h0: u32 = 0x6a09e667;
    let mut h1: u32 = 0xbb67ae85;
    let mut h2: u32 = 0x3c6ef372;
    let mut h3: u32 = 0xa54ff53a;
    let mut h4: u32 = 0x510e527f;
    let mut h5: u32 = 0x9b05688c;
    let mut h6: u32 = 0x1f83d9ab;
    let mut h7: u32 = 0x5be0cd19;

    let mut a = h0;
    let mut b = h1;
    let mut c = h2;
    let mut d = h3;
    let mut e = h4;
    let mut f = h5;
    let mut g = h6;
    let mut h = h7;

    let mut r: usize = 0;
    while r < 64 {
        let s1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25);
        let ch = (e & f) ^ ((e ^ 0xffffffff) & g);
        let temp1 = (h + s1 + ch + SHA256_K[r] + w[r]) & 0xffffffff;
        let s0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22);
        let maj = (a & b) ^ (a & c) ^ (b & c);
        let temp2 = (s0 + maj) & 0xffffffff;

        h = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xffffffff;
        r = r + 1;
    }

    h0 = (h0 + a) & 0xffffffff;
    h7 = (h7 + h) & 0xffffffff;
    Sha256Digest { h0: h0, h7: h7 }
}

pub fn hof_sha256_native_demo() -> u64 {
    // 1. First-class function pointers + reassignment
    let mut op: fn(u64, u64) -> u64 = add_u64;
    if op(10, 32) != 42 {
        return 1;
    }
    op = mul_u64;
    if op(6, 7) != 42 {
        return 2;
    }

    // Passing named function pointer to higher-order function
    if apply_twice(5, double_u64) != 20 {
        return 3;
    }

    // 2. Higher-order impl Fn with capturing closure
    let factor: u64 = 3;
    let bias: u64 = 1;
    if apply_twice(4, |v| v * factor + bias) != 40 {
        return 4;
    }

    // Higher-order impl FnMut mutating captured outer variable
    let mut acc: u64 = 0;
    let cnt = for_each_byte(b"Rune", |b| {
        acc = acc + b;
    });
    if cnt != 4 || acc != 410 {
        return 5;
    }

    // 3. Zero-stub native FIPS 180-4 SHA-256 verification
    let d0 = sha256_short(b"");
    if d0.h0 != 0xe3b0c442 || d0.h7 != 0x7852b855 {
        return 6;
    }
    let d1 = sha256_short(b"abc");
    if d1.h0 != 0xba7816bf || d1.h7 != 0xf20015ad {
        return 7;
    }
    let d2 = sha256_short(b"RuneSys");
    if d2.h0 != 0x105d1f63 || d2.h7 != 0x00add7c7 {
        return 8;
    }

    42
}
