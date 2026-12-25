macro_rules! make_const {
    ($name:ident, $val:expr) => {
        pub const $name: u64 = $val;
    };
}

macro_rules! sum_all {
    ($( $x:expr ),+) => {
        0 $( + $x )+
    };
}

make_const!(MACRO_SEED, 7);

trait Scorable {
    fn score(v: u64) -> u64;
}

impl Scorable for BoxedVal {
    pub fn score(v: u64) -> u64 {
        v * 2
    }
}

pub fn id_add<T>(a: T, b: T) -> T {
    a + b
}

pub fn checked_step(x: u64) -> u64 {
    if x < 10 {
        x * 2 + 1
    } else {
        2
    }
}

pub fn try_add(x: u64) -> u64 {
    let v = checked_step(x)?;
    v
}

pub async fn async_add(x: u64) -> u64 {
    x + 0
}

pub fn app_main() -> u64 {
    let s1 = sum_all!(2, 3, 5);
    let s2 = id_add::<u64>(MACRO_SEED, 3);
    let s3 = BoxedVal::score(4);
    let bonus = 4;
    let add_b = |x| x + bonus;
    let s4 = add_b(6);
    let s5 = try_add(2);
    let s6 = block_on(async_add(2));
    s1 + s2 + s3 + s4 + s5 + s6
}
