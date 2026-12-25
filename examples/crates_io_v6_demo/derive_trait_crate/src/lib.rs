#[derive(Default, Clone, PartialEq)]
pub struct Point {
    pub x: u64,
    pub y: u64,
}

pub trait Scorable {
    fn base(&self) -> u64;
    fn double_score(&self) -> u64 {
        self.base() * 2
    }
}

impl Point {
    pub fn new(x: u64, y: u64) -> Point {
        Point { x, y }
    }
}

impl Scorable for Point {
    fn base(&self) -> u64 {
        self.x + self.y
    }
}

pub fn verify_v6_frontend() -> u64 {
    let p0 = Point::default();
    let p1 = Point::new(10, 11);
    let p2 = p1.clone();
    let same = p1.eq(&p2);
    let diff = p1.eq(&p0);
    if same && !diff {
        p2.double_score()
    } else {
        0
    }
}
