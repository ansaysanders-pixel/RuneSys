use std::borrow::Cow;
use std::marker::PhantomData;

pub fn cow_demo() -> u64 {
    let mut c1 = Cow::Borrowed(20);
    let c2 = Cow::Owned(18);
    let mut score = 0u64;
    if c1.is_borrowed() && !c1.is_owned() { score = score + 2; }
    let v1 = c1.to_mut();
    if c1.is_owned() { score = score + v1; }
    if c2.is_owned() { score = score + c2.into_owned(); }
    score
}

pub fn phantom_demo() -> u64 {
    let p1 = PhantomData;
    let p2 = PhantomData::default();
    if p1 == p2 { 2 } else { 0 }
}
