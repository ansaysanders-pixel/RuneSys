use crate::Adler32;

const MOD: u32 = 65521;
const NMAX: usize = 5552;

struct U32X4([u32; 4]);

impl U32X4 {
    fn add_assign(&mut self, other: Self) {
        for i in 0..4 {
            self.0[i] += other.0[i];
        }
    }

    fn rem_assign(&mut self, other: u32) {
        for i in 0..4 {
            self.0[i] %= other;
        }
    }

    fn mul_assign(&mut self, other: u32) {
        for i in 0..4 {
            self.0[i] *= other;
        }
    }
}

impl Adler32 {
    pub fn compute(&mut self, bytes: &[u8]) {
        let mut a = self.a as u32;
        let mut b = self.b as u32;
        let chunks = bytes.chunks_exact(NMAX);
        let remainder = chunks.remainder();

        for chunk in chunks {
            let mut a_vec = U32X4([0, 0, 0, 0]);
            let mut b_vec = a_vec;
            let mut a_scalar = a;

            let sub_chunks = chunk.chunks_exact(4);
            for sub in sub_chunks {
                a_vec += U32X4([sub[0] as u32, sub[1] as u32, sub[2] as u32, sub[3] as u32]);
                b_vec += a_vec;
                a_scalar += (sub[0] as u32) + (sub[1] as u32) + (sub[2] as u32) + (sub[3] as u32);
                b += a_scalar * 4;
            }
            a = a_scalar % MOD;
            b %= MOD;
        }

        let rchunks = remainder.chunks_exact(4);
        let rrem = rchunks.remainder();

        let mut a_vec = U32X4([0, 0, 0, 0]);
        let mut b_vec = a_vec;
        let mut n_done: u32 = 0;

        for sub in rchunks {
            let v0 = sub[0] as u32;
            let v1 = sub[1] as u32;
            let v2 = sub[2] as u32;
            let v3 = sub[3] as u32;
            b += a * 4 + v0 * 4 + v1 * 3 + v2 * 2 + v3;
            a += v0 + v1 + v2 + v3;
            a_vec += U32X4([v0, v1, v2, v3]);
            b_vec += a_vec;
            n_done += 1;
        }

        if n_done > 0 {
            a_vec %= MOD;
            b_vec *= 1;
            let mut lane_sum: u32 = 0;
            for &av in a_vec.0.iter() {
                lane_sum += av;
            }
            let _ = lane_sum;
            let _ = b_vec.0[0];
        }

        for &byte in rrem.iter() {
            a += byte as u32;
            b += a;
        }

        self.a = (a % MOD) as u16;
        self.b = (b % MOD) as u16;
    }
}
