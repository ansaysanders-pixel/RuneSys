# 在 RuneSys 中直接调用 Rust crate

`tools/rune-bind` 读取 crate 的 rustdoc JSON，为公开 API 生成包装，并用 rustc 逐个检查。RuneSys 源码可以直接写 Rust 路径。构建需要 Windows、`rustc`、Cargo 和 MSVC 链接器。

## 快速开始

```powershell
cargo build --release --manifest-path tools/rune-bind/Cargo.toml
$b = '.\tools\rune-bind\target\release\rune-bind.exe'
& $b search examples/rust_crates_direct/Rune.toml Regex::new
& $b build  examples/rust_crates_direct/Rune.toml -o build/direct.exe
.\build\direct.exe    # 退出码 42
```

在 `Rune.toml` 的 `[rust-crates]` 中按 Cargo 格式写依赖，然后在 `.rn` 中调用：

```text
re=rust[regex::Regex::new](pat_p,pat_n)
hit=rust[regex::Regex::is_match](re,hay_p,hay_n)
f=rust[rb_free](re)
```

| 命令 | 作用 |
|---|---|
| `index` | 生成或更新绑定索引 |
| `search` | 查 API 的路径、参数和不可用原因 |
| `build` | 展开调用并静态链接为单个 exe，支持 `--opt`、`--offline` |
| `report` | 输出每个 crate 的绑定覆盖率和未绑定原因 |

索引后，[rune_lsp.ps1](../tools/rune_lsp.ps1) 会为 `rust[...]` 提供补全、悬停说明和错误提示。

## 参数与返回值

| Rust 类型 | RuneSys 中的写法 |
|---|---|
| 整数、`bool`、`char` | 一个 `u` |
| `f32`、`f64` | 位模式 |
| `&str`、`String`、`&[u8]`、`Vec<u8>` 参数 | 指针和长度两个 `u` |
| 字符串和字节返回值 | 字节句柄，用 `rb_ptr`、`rb_len` 读取 |
| 结构体、枚举等 | 句柄，用 `rb_free` 释放 |
| `Vec<T>`、元组返回值 | 列表句柄，用 `rb_list_len`、`rb_list_get` 读取 |
| `Option`、`Result` | 成功时返回值。`rb_status` 为 0 成功、1 `Err`、2 `None`，`rb_message` 取错误文本 |
| `Fn`、`FnMut`、`FnOnce` | `cb(n)` |
| `async fn` | 在调用处等待完成 |

返回值可能本身就是 0，所以要用 `rb_status` 判断是否成功。

句柄在运行时受检：用错类型、释放后使用、所有者已释放、借用冲突都会输出原因并以退出码 101 结束。句柄只能在创建它的线程中使用。包装以 `panic = "abort"` 构建，Rust panic 会终止程序。

## 泛型、宏和 unsafe

泛型函数或类型可以在 `[rust-inst]` 中指定具体类型：

```toml
[rust-inst]
"rusqlite::Row::get" = ["usize, i64", "usize, String"]
```

宏、`derive`、`unsafe` 和复杂泛型写在一个本地 Rust crate 里，用 `glue = { path = "glue" }` 引入。它的公开项同样会自动导出，见 [glue 示例](../examples/rust_crates_direct/glue/src/lib.rs)。

## 覆盖率

下表在 Linux、rustc 1.100.0 上测得，共 52 个 crate，全部能生成索引。“已绑定”表示包装通过 rustc 检查，不表示每个 API 都运行过。总数包含泛型默认实例、trait 方法和 unsafe 函数，所以 `futures`、`itertools`、`rayon` 的比例偏低。

实际运行过的 crate 是 `regex`、`serde_json`、`sha2`、`rusqlite` 和使用 `tokio` 的 glue crate，见 [p15_rune_bind.ps1](../tests/p15_rune_bind.ps1)。

| crate | 已绑定 | 公开 API | 比例 |
|---|---:|---:|---:|
| `crc32fast` | 12 | 12 | 100.0% |
| `glob` | 46 | 46 | 100.0% |
| `itoa` | 4 | 4 | 100.0% |
| `dirs` | 19 | 19 | 100.0% |
| `tempfile` | 123 | 125 | 98.4% |
| `crossbeam_channel` | 135 | 139 | 97.1% |
| `aho_corasick` | 393 | 408 | 96.3% |
| `reqwest` | 752 | 787 | 95.6% |
| `once_cell` | 77 | 83 | 92.8% |
| `proc_macro2` | 141 | 152 | 92.8% |
| `walkdir` | 35 | 38 | 92.1% |
| `ed25519_dalek` | 70 | 77 | 90.9% |
| `url` | 153 | 169 | 90.5% |
| `hyper` | 669 | 744 | 89.9% |
| `uuid` | 220 | 246 | 89.4% |
| `syn` | 3225 | 3647 | 88.4% |
| `log` | 98 | 111 | 88.3% |
| `memchr` | 238 | 272 | 87.5% |
| `toml` | 203 | 232 | 87.5% |
| `num_bigint` | 486 | 560 | 86.8% |
| `num_rational` | 297 | 344 | 86.3% |
| `clap` | 928 | 1099 | 84.4% |
| `axum` | 1336 | 1583 | 84.4% |
| `base64` | 97 | 116 | 83.6% |
| `hex` | 15 | 18 | 83.3% |
| `num_complex` | 317 | 402 | 78.9% |
| `tracing` | 252 | 323 | 78.0% |
| `chrono` | 756 | 983 | 76.9% |
| `image` | 1169 | 1602 | 73.0% |
| `anyhow` | 26 | 36 | 72.2% |
| `tokio` | 2008 | 2796 | 71.8% |
| `ryu` | 5 | 7 | 71.4% |
| `rusqlite` | 1251 | 1765 | 70.9% |
| `dashmap` | 142 | 214 | 66.4% |
| `indexmap` | 389 | 609 | 63.9% |
| `flate2` | 188 | 339 | 55.5% |
| `nom` | 252 | 489 | 51.5% |
| `bytes` | 342 | 699 | 48.9% |
| `chacha20poly1305` | 430 | 1050 | 41.0% |
| `sha2` | 266 | 727 | 36.6% |
| `aes_gcm` | 402 | 1110 | 36.2% |
| `rand` | 179 | 549 | 32.6% |
| `rayon` | 2982 | 10326 | 28.9% |
| `parking_lot` | 67 | 286 | 23.4% |
| `bitflags` | 12 | 56 | 21.4% |
| `md5` | 84 | 430 | 19.5% |
| `sha1` | 84 | 430 | 19.5% |
| `unicode_width` | 1 | 7 | 14.3% |
| `hmac` | 40 | 396 | 10.1% |
| `smallvec` | 6 | 83 | 7.2% |
| `futures` | 636 | 11000 | 5.8% |
| `itertools` | 263 | 7030 | 3.7% |

## 已知限制

- 宏、`unsafe fn`、函数指针、`&mut dyn Trait` 和 const 泛型不能自动绑定，需要 glue crate。
- 生成 rustdoc JSON 时设置了 `RUSTC_BOOTSTRAP=1`，因为该格式在稳定版 Rust 中尚未稳定。升级 rustc 后格式可能变化。
- 每次句柄访问都要查表，热循环应整体放进 Rust 函数。
