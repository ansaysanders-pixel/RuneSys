use core::hash::Hasher;

// 1. Subsystem 1: Compile-time const fn evaluator (if/else, let, recursion, precedence)
const fn mix_seed(a: u64, b: u64) -> u64 {
    let hi = if a > b { a } else { b };
    let lo = if a > b { b } else { a };
    (hi << 2) + lo
}

const fn fib_const(n: u64) -> u64 {
    if n <= 1 {
        n
    } else {
        fib_const(n - 1) + fib_const(n - 2)
    }
}

const SEED: u64 = mix_seed(7, 3) + 11;
const FIB10: u64 = fib_const(10);
const MASK: u64 = (1 << 8) - 1;
const FIB_TABLE: [u64; 3] = [fib_const(5), fib_const(6), fib_const(7)];

// 2. Subsystem 1: match `@` pattern bindings with range, guard, and grouped OR
fn classify_at(x: u64) -> u64 {
    match x {
        n @ 1..=10 if n % 2 == 0 => n * 3,
        n @ 1..=10 => n + 100,
        v @ (20 | 30 | 40) => v + 2,
        _ => 0,
    }
}

// 3. Subsystem 2: Associated Types (`type Item = ...;` & `Self::Item`) across two distinct impls
#[derive(Clone, Copy, PartialEq, Eq)]
pub struct Point {
    pub x: u64,
    pub y: u64,
}

pub trait Producer {
    type Item;
    fn produce(&self) -> Self::Item;
}

pub struct PointMaker {
    pub base: u64,
}

impl Producer for PointMaker {
    type Item = Point;
    fn produce(&self) -> Self::Item {
        Point { x: self.base, y: self.base + 10 }
    }
}

pub struct ScalarMaker {
    pub val: u64,
}

impl Producer for ScalarMaker {
    type Item = u64;
    fn produce(&self) -> Self::Item {
        self.val * 2
    }
}

pub fn constfn_assoc_at_demo() -> u64 {
    // Verify compile-time const fn evaluation
    if SEED != 42 || FIB10 != 55 || MASK != 255 {
        return 501;
    }
    if FIB_TABLE[0] != 5 || FIB_TABLE[1] != 8 || FIB_TABLE[2] != 13 {
        return 502;
    }

    // Verify match `@` pattern bindings
    if classify_at(6) != 18 || classify_at(7) != 107 || classify_at(40) != 42 || classify_at(99) != 0 {
        return 503;
    }

    // Verify associated types `Self::Item` on two distinct types without collision
    let pm = PointMaker { base: 16 };
    let p = pm.produce();
    if p.x != 16 || p.y != 26 || (p.x + p.y) != 42 {
        return 504;
    }
    let sm = ScalarMaker { val: 21 };
    if sm.produce() != 42 {
        return 505;
    }

    // Verify alongside unmodified crates.io adler2 & fnv
    if ::adler2::adler32_slice(b"Wikipedia") != 0x11E60398 {
        return 506;
    }
    let mut h = ::fnv::FnvHasher::default();
    h.write(b"foobar");
    if h.finish() != 0x85944171f73967e8 {
        return 507;
    }

    42
}
