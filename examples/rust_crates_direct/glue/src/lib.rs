//! Macros, derives and generics live here as ordinary Rust; rune-bind exports every public item.
use serde::{Deserialize, Serialize};
use tokio::io::{AsyncReadExt, AsyncWriteExt};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Order {
    pub item: String,
    pub qty: u64,
    pub price: f64,
}

impl Order {
    pub fn parse(json: &str) -> serde_json::Result<Order> {
        serde_json::from_str(json)
    }
    pub fn total(&self) -> u64 {
        (self.qty as f64 * self.price) as u64
    }
}

/// Sends `msg` through a real loopback TCP connection and returns the echo.
pub async fn echo(msg: &str) -> std::io::Result<String> {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
    let addr = listener.local_addr()?;
    let server = async {
        let (mut s, _) = listener.accept().await?;
        let mut b = vec![0; msg.len()];
        s.read_exact(&mut b).await?;
        s.write_all(&b).await
    };
    let client = async {
        let mut s = tokio::net::TcpStream::connect(addr).await?;
        s.write_all(msg.as_bytes()).await?;
        let mut b = vec![0; msg.len()];
        s.read_exact(&mut b).await?;
        Ok::<_, std::io::Error>(b)
    };
    let (sent, got) = tokio::join!(server, client);
    sent?;
    String::from_utf8(got?).map_err(std::io::Error::other)
}

pub fn map_sum(n: u64, f: impl Fn(u64) -> u64) -> u64 {
    (1..=n).map(f).sum()
}
