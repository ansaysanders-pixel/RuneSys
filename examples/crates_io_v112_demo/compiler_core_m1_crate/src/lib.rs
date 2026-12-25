macro_rules! eval_op {
    (add $x:expr, $y:expr) => { ($x) + ($y) };
    (mul $x:expr, $y:expr) => { ($x) * ($y) };
    (neg $x:expr) => { -($x) };
}

pub struct Vec2 {
    x: i64,
    y: i64,
}

impl Vec2 {
    pub fn new(x: i64, y: i64) -> Self {
        Vec2 { x: x, y: y }
    }

    pub fn add_assign(&mut self, other: Vec2) {
        self.x += other.x;
        self.y += other.y;
    }

    pub fn add(self, other: Vec2) -> Self {
        Vec2 {
            x: self.x + other.x,
            y: self.y + other.y,
        }
    }
}

pub fn compiler_core_m1_demo() -> u64 {
    let mut acc: u64 = 0;

    // 1. True two's-complement signed comparisons
    let a: i64 = -10;
    let b: i64 = 3;
    let c: i64 = -5;
    let d: i64 = -1;
    if a < b { acc += 4; }
    if b > a { acc += 2; }
    if c <= c { acc += 2; }
    if d >= c { acc += 2; }

    // 2. True truncating signed division & remainder
    let q1: i64 = a / b;
    let r1: i64 = a % b;
    let neg2: i64 = -2;
    let q2: i64 = a / neg2;
    if q1 == -3 { acc += 3; }
    if r1 == -1 { acc += 3; }
    if q2 == 5 { acc += 2; }

    // 3. True arithmetic right shift
    let s1: i64 = -16;
    if (s1 >> 2) == -4 { acc += 3; }
    if (d >> 5) == -1 { acc += 1; }

    // 4. Signed integer std methods
    let m7: i64 = -7;
    let p5: i64 = 5;
    let m9: i64 = -9;
    if m7.abs() == 7 { acc += 2; }
    if m7.is_negative() { acc += 1; }
    if p5.is_positive() { acc += 1; }
    if m9.signum() == -1 { acc += 1; }
    if c.min(b) == -5 { acc += 1; }

    // 5. Narrow signed cast sign-extension (251u64 as i8 == -5)
    let raw_u: u64 = 251;
    let narrow_i8: i8 = raw_u as i8;
    if narrow_i8 == -5 { acc += 2; }

    // 6. Multi-arm literal-matching macro_rules!
    if eval_op!(add 1, 2) == 3 { acc += 2; }
    if eval_op!(mul 2, 3) == 6 { acc += 2; }
    if eval_op!(neg 4) == -4 { acc += 2; }

    // 7. Operator trait dispatch (+= and +) on user struct Vec2
    let mut v = Vec2::new(-3, 5);
    v += Vec2::new(5, -2);
    let v2 = v + Vec2::new(1, 0);
    acc += (v2.x + v2.y) as u64;

    acc
}
