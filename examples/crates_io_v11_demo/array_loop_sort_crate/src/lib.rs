pub fn sort_and_search() -> u64 {
    let mut arr = [42, 7, 19, 3, 25];
    arr.sort();
    let has19: u64 = if arr.contains(19) { 1 } else { 0 };
    let has99: u64 = if arr.contains(99) { 1 } else { 0 };
    arr.reverse();
    arr[0] * 10 + arr[4] + has19 * 100 + has99 * 1000
}

pub fn repeat_array_sum(val: u64, n: u64) -> u64 {
    let a = [val; n];
    let mut s: u64 = 0;
    for x in a.iter() {
        s += x;
    }
    s
}

pub fn loop_break_continue_test(limit: u64) -> u64 {
    let mut i: u64 = 0;
    let mut sum: u64 = 0;
    let res: u64 = loop {
        i += 1;
        if i == 3 {
            continue;
        }
        if i > limit {
            break sum;
        }
        sum += i;
    };
    res
}
