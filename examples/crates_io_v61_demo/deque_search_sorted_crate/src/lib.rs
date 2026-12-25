pub fn deque_sorted_partition_demo() -> u64 {
    let mut d = VecDeque::new();
    d.push_back(20);
    d.push_back(30);
    d.push_back(40);
    d.push_front(10);
    let s1 = if d.is_sorted() { 10 } else { 0 };
    let p1 = d.partition_point(25);
    let p2 = d.partition_point(50);
    d.push_back(5);
    let s2 = if d.is_sorted() { 100 } else { 1 };
    s1 + p1 + p2 + s2
}

pub fn deque_binary_search_demo() -> u64 {
    let mut d = VecDeque::new();
    d.push_back(20);
    d.push_back(30);
    d.push_back(40);
    d.push_front(10);
    let f = d.binary_search(30).unwrap();
    let m = d.binary_search(25).unwrap_or(99);
    f + m
}
