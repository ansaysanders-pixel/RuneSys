use std::alloc::Layout;
use std::mem::MaybeUninit;

pub fn mem_layout_demo() -> u64 {
    let mut acc: u64 = 0;

    let l1 = Layout::from_size_align(5, 8);
    acc += l1.padding_needed_for(8);
    acc += l1.pad_to_align();

    let l2 = Layout::array(4, 4, 3);
    acc += l2.size();
    acc += l2.dangling_addr();

    let m1 = MaybeUninit::uninit();
    if !m1.is_init() {
        acc += 1;
    }
    m1.write(10);
    acc += m1.assume_init();

    let m2 = MaybeUninit::zeroed();
    if m2.is_init() {
        acc += 1;
    }
    acc += m2.assume_init();

    let m3 = MaybeUninit::new(3);
    acc += m3.assume_init();

    acc
}
