pub trait Scorer {
    fn score(&self, x: u64) -> u64;
}

struct LinearScorer {
    factor: u64,
}
impl Scorer for LinearScorer {
    fn score(&self, x: u64) -> u64 {
        x.wrapping_mul(self.factor)
    }
}

struct BonusScorer {
    addend: u64,
}
impl Scorer for BonusScorer {
    fn score(&self, x: u64) -> u64 {
        x.wrapping_add(self.addend)
    }
}

pub fn make_scorer(kind: u64, param: u64) -> Box<dyn Scorer> {
    if kind == 0 {
        Box::new(LinearScorer { factor: param })
    } else {
        Box::new(BonusScorer { addend: param })
    }
}

pub fn eval_dyn(s: &dyn Scorer, x: u64) -> u64 {
    s.score(x)
}

pub struct Holder {
    vals: Vec<u64>,
}

impl Holder {
    pub fn new(a: u64, b: u64) -> Self {
        Self { vals: vec![a, b] }
    }
}

pub fn read_holder(h: &Holder) -> u64 {
    h.vals.iter().copied().sum()
}
