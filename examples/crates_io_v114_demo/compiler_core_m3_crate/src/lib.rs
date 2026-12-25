#[cfg(test)]
mod tests {
    #[test]
    fn should_be_skipped_by_cfg() {
        let _ = unknown_test_only_symbol();
    }
}

#[cfg(unix)]
pub fn platform_tag() -> u64 {
    999
}

#[cfg(all(windows, target_arch = "x86_64", target_pointer_width = "64", target_endian = "little"))]
pub fn platform_tag() -> u64 {
    10
}

#[cfg(feature = "simd")]
pub fn feature_bonus() -> u64 {
    888
}

#[cfg(not(feature = "simd"))]
pub fn feature_bonus() -> u64 {
    5
}

pub trait Scorable {
    fn base(&self) -> u64;
    fn doubled(&self) -> u64 {
        self.base() * 2
    }
}

pub struct Metric {
    pub val: u64,
}

pub struct Bonus {
    pub val: u64,
    pub weight: u64,
}

impl Scorable for Metric {
    fn base(&self) -> u64 {
        self.val
    }
}

impl Scorable for Bonus {
    fn base(&self) -> u64 {
        self.val * self.weight
    }
}

pub fn score_of<T>(item: T) -> u64 {
    item.doubled()
}

pub fn pick_higher<T>(a: T, b: T) -> T {
    if a.base() >= b.base() {
        a
    } else {
        b
    }
}

pub fn clamp_signed<T>(x: T, lo: T, hi: T) -> T {
    if x < lo {
        lo
    } else if x > hi {
        hi
    } else {
        x
    }
}

pub fn compiler_core_m3_demo() -> u64 {
    let p = platform_tag();
    let f = feature_bonus();
    if p != 10 || f != 5 {
        return 101;
    }

    let m = Metric { val: 3 };
    let b = Bonus { val: 2, weight: 3 };

    // Trait-qualified dispatch + UFCS dispatch
    let t_base = Scorable::base(&m);
    let u_dbl = <Bonus as Scorable>::doubled(&b);
    if t_base != 3 || u_dbl != 12 {
        return 102;
    }

    // Generic call type inference without turbofish + return struct type propagation
    let s_m = score_of(m);
    let m1 = Metric { val: 4 };
    let m2 = Metric { val: 9 };
    let winner = pick_higher(m1, m2);
    if s_m != 6 || winner.base() != 9 || winner.doubled() != 18 {
        return 103;
    }

    // Generic signed integer inference without turbofish
    let neg50: i64 = -50;
    let neg10: i64 = -10;
    let pos10: i64 = 10;
    let clamped = clamp_signed(neg50, neg10, pos10);
    if clamped != -10 || !clamped.is_negative() {
        return 104;
    }

    p + f + s_m + u_dbl + winner.base()
}
