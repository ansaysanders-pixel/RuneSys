// Middle dependency crate depending on dep_primitives_crate

use dep_primitives_crate::Pair;

pub struct Tagged<T> {
    pub item: T,
    pub weight: u64,
}

impl<T> Tagged<T> {
    pub fn wrap(item: T, weight: u64) -> Self {
        Tagged { item: item, weight: weight }
    }

    pub fn unwrap_item(&self) -> T {
        self.item
    }
}

pub fn score_pair(p: Pair<u64>) -> u64 {
    dep_primitives_crate::mix64(p.first, p.second)
}
