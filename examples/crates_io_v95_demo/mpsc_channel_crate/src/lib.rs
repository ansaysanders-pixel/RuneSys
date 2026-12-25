use std::sync::mpsc::Channel;

pub fn mpsc_demo() -> u64 {
    let ch = Channel::new();
    let _ = ch.send(15);
    let _ = ch.send(25);
    let mut score = 0u64;
    if ch.len() == 2 && !ch.is_empty() { score = score + 2; }
    let v1 = ch.recv().unwrap();
    let v2 = ch.try_recv().unwrap();
    let empty_err = ch.try_recv();
    if ch.is_empty() && empty_err.is_err() {
        score = score + v1 + v2;
    }
    score
}
