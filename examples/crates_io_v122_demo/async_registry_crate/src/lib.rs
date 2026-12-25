use adler2::Adler32;

async fn compute_wiki_adler() -> u32 {
    adler2::adler32_slice(b"Wikipedia")
}

async fn compute_resumed_adler() -> u32 {
    let mut h = Adler32::new();
    h.write_slice(b"Wiki");
    let partial = h.checksum();
    let mut h2 = Adler32::from_checksum(partial);
    h2.write_slice(b"pedia");
    h2.checksum()
}

async fn async_pipeline(base: u64) -> u64 {
    let c1 = compute_wiki_adler().await;
    let c2 = compute_resumed_adler().await;
    if c1 != 0x11E60398 {
        return 101;
    }
    if c2 != 0x11E60398 {
        return 102;
    }
    let r = std::future::ready(10).await;
    let blk = async {
        let x = base + 5;
        x * 2
    }.await;
    let mv = async move {
        r + blk
    }.await;
    mv
}

struct CountdownFuture {
    remaining: u64,
    acc: u64,
}

impl CountdownFuture {
    fn new(steps: u64) -> Self {
        CountdownFuture {
            remaining: steps,
            acc: 0,
        }
    }

    fn poll_step(&mut self) -> Option<u64> {
        if self.remaining == 0 {
            return Some(self.acc);
        }
        self.acc += self.remaining;
        self.remaining -= 1;
        None
    }
}

pub fn async_registry_demo() -> u64 {
    // base = 7 -> blk = (7 + 5) * 2 = 24 -> mv = 10 + 24 = 34
    let pipe_res = futures::executor::block_on(async_pipeline(7));
    if pipe_res != 34 {
        return pipe_res;
    }

    // Cooperative Future polling loop: 4 + 3 + 2 + 1 = 10 (5 polls total)
    let mut fut = CountdownFuture::new(4);
    let mut polls: u64 = 0;
    let mut done_val: u64 = 0;
    loop {
        polls += 1;
        match fut.poll_step() {
            Some(v) => {
                done_val = v;
                break;
            }
            None => {}
        }
    }
    if done_val != 10 || polls != 5 {
        return 103;
    }

    // 34 + 10 - 2 = 42
    pipe_res + done_val - 2
}
