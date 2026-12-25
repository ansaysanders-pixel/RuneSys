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
| `glue` | 为不能直接调用的 API 生成 Rust 骨架，可由 AI 命令补全 |
| `glue-check` | 编译 glue crate 并更新它的绑定 |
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

`unsafe fn` 能自动绑定时，源码中要写明 `rust[unsafe 路径](参数)`。由调用者保证它的安全条件。

`get` 这类既接受下标又接受键的方法有两个名字，例如 `toml::Value::get` 和 `toml::Value::get<&str>`。

## 需要写 Rust 时让 AI 补全

宏、`derive` 和复杂泛型写在名为 `glue` 的本地 Rust crate 里，它的公开项会自动导出。`rune-bind glue` 负责生成骨架，并检查写好的代码：

```powershell
& $b glue Rune.toml 'anyhow::ensure!'
& $b glue Rune.toml glue::hmac_sha256 --want "HMAC-SHA256 of msg under key"
& $b glue-check Rune.toml
```

1. 第一次运行时创建 `glue/`，并写入 `[rust-crates]`。
2. 命令在 `glue/src/lib.rs` 中写入带 `<rune-glue 名称>` 标记的骨架，并输出给 AI 的完整要求。AI Agent 只替换标记之间的内容。
3. `glue-check` 编译 glue，列出可在 RuneSys 中调用的写法。未写完的骨架不能调用，会在编译时报错。

也可以让 `rune-bind` 直接调用 AI。命令从标准输入读取要求，向标准输出写代码。rustc 报错会自动发回，最多尝试 4 次，仍失败时恢复原来的骨架：

```powershell
& $b glue Rune.toml 'anyhow::ensure!' --ai '你的 AI 命令'
$env:RUNE_GLUE_AI = '你的 AI 命令'    # 供编辑器使用
```

编辑器在不能直接调用的路径上提供快速修复，执行 `rune.rustGlue`。设置了 `RUNE_GLUE_AI` 时由 AI 写代码，否则只生成骨架。AI 命令只从参数和环境变量读取，不从 `Rune.toml` 读取。

rustc 只检查类型和借用，不检查逻辑。AI 写的代码仍要审阅，并用实际输入运行。示例见 [glue](../examples/rust_crates_more/glue/src/lib.rs)。

## 覆盖率

下表在 Linux、rustc 1.100.0 上测得，共 52 个 crate，合计 21148 / 23801（88.9%）。“已绑定”表示包装通过 rustc 检查，不表示每个 API 都运行过。每个 API 定义只计一次，泛型的多个实例不重复计数，所以不能与 v2.4 的表直接比较。`typenum` 的类型级数字没有可调用的内容，不计入。

在 Windows 上实际运行过的 crate 见 [p15_rune_bind.ps1](../tests/p15_rune_bind.ps1)，对应示例是 [rust_crates_direct](../examples/rust_crates_direct/main.rn) 和 [rust_crates_more](../examples/rust_crates_more/main.rn)。

| crate | 已绑定 | 公开 API | 比例 |
|---|---:|---:|---:|
| `crc32fast` | 12 | 12 | 100.0% |
| `dirs` | 19 | 19 | 100.0% |
| `glob` | 46 | 46 | 100.0% |
| `itoa` | 4 | 4 | 100.0% |
| `num_bigint` | 556 | 556 | 100.0% |
| `num_complex` | 144 | 144 | 100.0% |
| `ryu` | 7 | 7 | 100.0% |
| `rusqlite` | 1747 | 1759 | 99.3% |
| `aho_corasick` | 380 | 383 | 99.2% |
| `base64` | 114 | 115 | 99.1% |
| `flate2` | 336 | 339 | 99.1% |
| `num_rational` | 82 | 83 | 98.8% |
| `memchr` | 268 | 272 | 98.5% |
| `syn` | 3175 | 3236 | 98.1% |
| `toml` | 201 | 205 | 98.0% |
| `chrono` | 853 | 872 | 97.8% |
| `tempfile` | 120 | 123 | 97.6% |
| `walkdir` | 37 | 38 | 97.4% |
| `reqwest` | 762 | 784 | 97.2% |
| `crossbeam_channel` | 127 | 131 | 96.9% |
| `proc_macro2` | 137 | 142 | 96.5% |
| `once_cell` | 80 | 83 | 96.4% |
| `smallvec` | 80 | 83 | 96.4% |
| `hyper` | 693 | 723 | 95.9% |
| `axum` | 1330 | 1400 | 95.0% |
| `bytes` | 301 | 318 | 94.7% |
| `dashmap` | 205 | 217 | 94.5% |
| `url` | 159 | 169 | 94.1% |
| `ed25519_dalek` | 70 | 75 | 93.3% |
| `tokio` | 1411 | 1531 | 92.2% |
| `uuid` | 207 | 227 | 91.2% |
| `indexmap` | 550 | 604 | 91.1% |
| `clap` | 890 | 981 | 90.7% |
| `image` | 908 | 1014 | 89.5% |
| `hex` | 16 | 18 | 88.9% |
| `log` | 95 | 107 | 88.8% |
| `sha2` | 327 | 375 | 87.2% |
| `md5` | 317 | 365 | 86.8% |
| `sha1` | 317 | 365 | 86.8% |
| `hmac` | 332 | 383 | 86.7% |
| `chacha20poly1305` | 254 | 295 | 86.1% |
| `parking_lot` | 210 | 258 | 81.4% |
| `rand` | 274 | 337 | 81.3% |
| `tracing` | 233 | 290 | 80.3% |
| `aes_gcm` | 396 | 520 | 76.2% |
| `anyhow` | 26 | 36 | 72.2% |
| `unicode_width` | 5 | 7 | 71.4% |
| `itertools` | 499 | 713 | 70.0% |
| `futures` | 996 | 1573 | 63.3% |
| `nom` | 280 | 448 | 62.5% |
| `rayon` | 547 | 960 | 57.0% |
| `bitflags` | 13 | 56 | 23.2% |

## 已知限制

- 宏、带 const 泛型参数的函数和部分复杂泛型不能自动绑定，需要 glue crate。原因用 `rune-bind search` 查看。
- 泛型类型默认只绑定一种具体类型，例如 `IndexMap<u64, u64>`。其他类型写在 `[rust-inst]` 或 glue crate 中。
- 生成 rustdoc JSON 时设置了 `RUSTC_BOOTSTRAP=1`，因为该格式在稳定版 Rust 中尚未稳定。升级 rustc 后格式可能变化。
- 每次句柄访问都要查表，热循环应整体放进 Rust 函数。
