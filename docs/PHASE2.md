# 第 2 期 · x86-64 自举与 Rust 互操作

在仓库根目录的 PowerShell 中执行。当前验收主机是 Windows x86-64。先根据依赖选择入口。

| 目标 | 入口 | 工具链和检查边界 |
|---|---|---|
| 低 token、自举、可独立构建的程序 | `r4 named`，`runec check/build/prove` | RuneSys 前端、受限区域检查器和原生后端，不依赖 Cargo、rustc 或 Python |
| 需要 Rust 泛型、过程宏、异步运行时及第三方 crate | `r4 rust`，`runec rust` 与 [构建工具](../tools/rust-native.ps1) | RuneSys 将逐行语法降级成 Rust，Cargo 和 rustc 负责编译、借用检查、宏展开、单态化和链接 |
| 已有手写 C/Win64 动态库边界 | [crate.ps1](../tools/crate.ps1) | 原有适配器路径仍可使用 |

这三种入口不能在函数体内任意混写。`r4 rust` 允许 Rust 类型、表达式与不安全代码。它没有 `r4 named` 的能力门或 `prove` 保证。只对信任的工程运行 Cargo，包括离线构建，依赖中的构建脚本和过程宏可以执行代码。

## 1 · 自举、借用与析构

~~~powershell
.\bootstrap\verify.ps1 -BuildOnly
.\tests\phase2.ps1
.\runec.exe fmt examples/early_drop.rn --allow-cap=ffi
.\runec.exe prove examples/early_drop.rn --allow-cap=ffi
.\runec.exe build examples/iter_chain.rn -o build/chain.exe --opt
if ($LASTEXITCODE -eq 0) { .\build\chain.exe ; $LASTEXITCODE } # 15
~~~

[early_drop.rn](../examples/early_drop.rn) 包含一个外层 `own`。在 `if` 中提前返回时，退出路径按逆序执行析构和释放，仍可继续执行的路径保留所有者。`drop_sites=2` 表示生成了两个静态清理位置。一次执行只走其中一条路径。`branch_joins=1` 表示分析了一处合并。若存活路径上已经释放，再次读会触发 `E_REGION_FREED`。条件性显式销毁外层 `own` 的场景仍保守拒绝。

实现位置按从 0 开始的函数号标注。编译器 [runec.RuneSys](../compiler/runec.RuneSys) 的首行是文件头，函数 n 在第 n+2 行。

- 1373–1376 处理两臂快照和合并，1387–1388 标记直接返回，1399 分配检查状态。当前支持 32 层结构化控制流、每函数 1,024 个区域槽。每层保留两个 24,576 字节快照。标记 0 表示没有 else，1 表示双臂，2 表示 then 返回且没有 else，3 表示仅 else 继续，4 表示 else 返回。仍有独立的指针、字段和语法预算。
- 1470–1474 生成作用域清理。对嵌套返回保留父作用域的清理记录。现有 `gstruct`、`drop_impl`、`own_struct`、`life` 反例见 [rust_parity.ps1](../tests/rust_parity.ps1)。任意字段移动、嵌套资源的递归 drop glue、循环不动点和 unwinding 仍需继续实现。
- 1533 允许以 `r3 ` 开头的自举源码最多 2 MiB。普通 r4 入口仍有 1 MiB 输入预算。改变输入上限不会解除内部数据结构上限。

## 2 · 原生迭代器、静态分派和调度

- [iter_chain.rn](../examples/iter_chain.rn) 对半开区间 0..10 依次加 2、保留小于 8 的值、跳过两个、取三个。最后累加 4、5、6 得到 15。`closure[plus(k;x):u]` 中 k 为显式捕获参数。`iter[range:n|map(plus,k)|sum]` 生成循环和静态调用。捕获参数随调用传递，不推断 `FnOnce`、`FnMut` 所有权。
- 1522–1526 处理迭代器。各层 `skip`、`take` 独立计数。`take(0)` 在取值前退出，`inspect` 运行回调并保留原值，`take_while` 遇到首个假值即停止。支持 `filter`、`sum`、`count`、`fold`、`any` 和 `all` 等组合。适配器阶段有预算。复杂的 zip、任意双端迭代与泛型收集器尚未全面验证。
- [std_traits.rn](../examples/std_traits.rn) 启用 `traits[std]`。`from(dst,src,v)` 与 `into(src,dst,v)` 均静态派发到 `tcall(dst,0,src,v)`。`display(ty,out,v)` 和 `debug(ty,out,v)` 分别占用 Trait 14 和 15 的方法 0。实参仍需满足该方法的字长 ABI。示例只将单个数字写入 8 字节缓冲，在接口中自行约定格式和容量。通用 Formatter 与自动派生由 Rust 目标支持。
- [poll_async.rn](../examples/poll_async.rn) 通过 `async_frame_size` 分配帧，初始化状态字，`async_fn` 返回轮询函数指针。`await_yield` 退出本轮，下一次轮询由 `await_ready(x)` 产生结果。`std/executor.rn` 任务持有帧指针，帧存活期必须覆盖任务。这个例子调度两次后返回 42。可用 `gat[0:0:T:T]` 与 `gat_apply(0,0,u)` 做有限的具名模板替换。两者都没有实现 Rust 完整的 Future 或高阶类型系统。

## 3 · 同一 rustc 工具链内的原生 Rust 调用

[工作区](../interop/rust-native/Cargo.toml) 包含三个包。应用使用 [main.rn](../interop/rust-native/src/main.rn)，普通 rlib 使用 [core/src/lib.rn](../interop/rust-native/core/src/lib.rn)，proc-macro 使用 [macros/src/lib.rn](../interop/rust-native/macros/src/lib.rn)。各入口的 `.rs` 只包含构建时生成的代码。共用 [build.rs](../interop/rust-native/build.rs) 调用 `runec rust`，按源文件和编译器变化触发重建。`Cargo.lock` 锁定依赖。测试工具链为 rustc/Cargo 1.98.1，依赖构建还需要对应系统工具链，例如 Windows MSVC 与 SQLite 的本地构建环境。

~~~powershell
.\runec.exe rust interop/rust-native/core/src/lib.rn
# 首次使用且本机没有锁定依赖时显式允许联网
.\tests\rust_native.ps1 -Fetch -WithFailures -Loopback
# 此后默认使用 --locked --offline
.\tests\rust_native.ps1 -WithFailures
.\tests\rust_native.ps1 -Release
.\tests\rust_semantics.ps1
$built = .\tools\rust-native.ps1
& $built.binary --offline --count 100
~~~

运行时 `--offline` 跳过本机 HTTP 请求。构建参数 `-Fetch` 只控制 Cargo 是否可以联网。`-Loopback` 使用 127.0.0.1 临时端口，不向外部服务发送应用数据。要替换应用可传 `-Source examples/my_app.rn`。要新增依赖，请修改受信任工作区的 Cargo.toml，并通过 Cargo 更新、审查其锁文件。

### 逐行语法

第一行必须为 `r4 rust`。一行对应一行生成源码。签名、类型、表达式及宏体遵循 Rust 语法。不要在会自动补分号的行尾再写分号。

~~~text
r4 rust
use rayon::prelude::*
fn main()
n=lit[100u64]
sum=(1..=n).into_par_iter().map(|x| x*x).sum::<u64>()
do assert_eq!(sum,338350)
end
~~~

| 输入 | 生成形式 |
|---|---|
| `@derive(...)` 或 `@tokio::main(...)` | 属性 `#[...]` |
| `struct`、`enum` | 公开类型，定义在同一行写完 |
| `def`、`fn`、`async` | 公开函数、私有函数、异步函数 |
| `trait`、`impl`、`if`、`else`、`while`、`for`、`end` | 打开或关闭块 |
| `x=expr`、`mut x=expr`、`wait mut x=expr` | 不可变绑定、可变绑定、`let mut x=(expr).await?;` |
| `do expr`、`give expr`、`ret expr` | 语句、尾表达式、显式返回 |
| `type`、`const`、`use` | 补充分号的声明 |

前端格式错误返回 `E_RUST_FORM` 和行号。构建工具读取 Cargo JSON 诊断，将主跨度的文件和行号映射回 `.rn`。列号及展开细节仍在生成的 Rust 代码中。七个编译失败用例分别覆盖移动后访问、返回局部引用、跨包孤儿规则、重叠实现、重复可变借用、跨线程传递 Rc 以及属性宏参数的跨度。

### 可验收的组合

[额外的语义测试](../examples/rust_semantics.rn) 实现泛型 Iterator、DoubleEndedIterator 与 ExactSizeIterator，将 rev、skip、step_by、take、filter_map、enumerate、map 和 chain 串接。两条分支分别移动结构体的左右字段，再检查剩余字段的析构。最后轮询一次持有资源的异步任务，在 Pending 时取消，断言资源只释放一次。预期结果为 [81, 26, 11, 99]，析构次序为 [2, 1, 1, 2, 3]。

- `visit<T,R,F>` 使用 [高阶生命周期约束](https://doc.rust-lang.org/reference/trait-bounds.html)，`Lending::Item<'a>` 使用 [泛型关联类型](https://doc.rust-lang.org/reference/items/associated-items.html)。`total<I,F>` 接受 IntoIterator 和 FnMut，通过 [Iterator](https://doc.rust-lang.org/std/iter/trait.Iterator.html) 组合并转换成 Score。`add_score` 是普通跨包 Rust 函数，没有 C 导出。
- [两个过程宏](../interop/rust-native/macros/src/lib.rn) 接收真实 [TokenStream](https://doc.rust-lang.org/reference/procedural-macros.html)。FieldCount 支持带生命周期、类型、常量参数和 where 子句的结构体，nonzero 注入参数检查，使用 mixed_site 与参数跨度。宏由 rustc 宿主加载。
- Serde、Clap、SQLx 派生，Tokio 多线程运行时，Rayon 并行平方和，SQLite 内存表读写，JSON 编解码、Axum 与 reqwest 回环 HTTP。reqwest 选择 rustls，校验了服务器名称构造。应用回环使用 HTTP。真实 HTTPS 下载来自下节的 WinHTTP。
- Release 在 Cargo 工作区启用 ThinLTO。自举后端的跨模块优化独立测试。未证明两种后端等价，也未测出任意迭代器、闭包都零开销。

## 4 · 原生 HTTPS 与锁定缓存

~~~powershell
.\tests\registry_lock.ps1
.\tests\registry_lock.ps1 -Online
.\runec.exe build tools/rune_https.rn -o bootstrap/out/rune_https.exe --allow-cap=cli,ffi,io,fs.w --opt
.\tools\registry.ps1 -CratesIo -UseNative -Name itoa -Req '=1.0.15' -CacheDir build/cache -CargoLock interop/crates/Cargo.lock
.\tools\registry.ps1 -CratesIo -Name itoa -Req '=1.0.15' -CacheDir build/cache -CargoLock interop/crates/Cargo.lock -Offline
~~~

不传 `-CargoLock` 时访问稀疏索引并过滤 yanked 版本。传入锁文件时只识别 Cargo 生成的 crates.io 稳定三段版本记录，从固定下载域名取包。只在校验通过后移动临时文件。缓存命中时重算摘要，拒绝损坏文件。离线未命中不会联网。原生下载器使用 Windows WinHTTP，单次响应上限 4 MiB。工具只取归档，不自动执行、解包或注入 Cargo 的内部缓存。完整传递依赖、features 及目标平台解析走 [Cargo](https://doc.rust-lang.org/cargo/reference/resolver.html)。

## 5 · 尚未证明或覆盖的能力

原生 [Rust ABI](https://doc.rust-lang.org/reference/items/external-blocks.html#abi) 没有跨版本稳定性保证。上述方案从源码用兼容工具链一起构建，无法承诺任意预编译 rlib、不同 rustc 版本或任意 crates.io 工程都可直接链接。`r4 rust` 的类型、生命周期、泛型和宏由 rustc 实现，尚无完全独立的 RuneSys MIR、Rust TokenStream 宿主或逐签名标准库复刻。通用运行时跨步向量化、自有对象级 LTO、跨平台完整运行、任意异步状态机自动析构、多线程数据竞争形式证明和端到端语义保持证明均未完成。自举哈希相同只说明生成结果可重复。
