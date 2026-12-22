# RuneSys 第 5 期 · Win64 原生链接和编译结果检查

> 此页保留第 5 期的函数号、测试数和哈希记录。最新 [第 6 期](PHASE6.md) 更改了归档候选筛选、异步帧布局、MIR 和形式验证命令，原生矩阵已增至 21 组。

## 从干净的源码复测

在仓库根目录用 PowerShell 运行。编译器与验证器均由 [RuneSys 自举源码](../compiler/runec.RuneSys) 实现。测试脚本生成输入、执行子进程和核对输出。

~~~powershell
.\bootstrap\verify.ps1 -BuildOnly
.\runec.exe check compiler/runec.RuneSys --allow-cap=cli,io,fs.r,fs.w
.\tests\phase5.ps1
.\tests\phase5_matrix.ps1 -Jobs 4
~~~

矩阵为每次运行创建独立的 `bootstrap/out/matrix_*`，保存各组的 `.log`、`.err` 和 `results.txt`。`-Jobs 1` 可串行复现。任意组失败、编译器哈希在运行中变化都会使矩阵失败。测试当前面向 Windows x86-64。

## 直接运行示例

~~~powershell
.\runec.exe fmt examples/p5_ptr_cb.rn --allow-cap=ffi
.\runec.exe build examples/p5_ptr_cb.rn -o bootstrap/out/callback.exe --opt --allow-cap=ffi
if ($LASTEXITCODE -eq 0) { & .\bootstrap\out\callback.exe; $LASTEXITCODE }
.\runec.exe prove examples/p5_loan.rn --allow-cap=ffi
.\runec.exe prove --e2e --require-result examples/p5_arith.rn
.\runec.exe prove --e2e examples/p5_ffi_spec.rn --allow-cap=ffi
.\runec.exe prove --verify-compiler
~~~

- [回调](../examples/p5_ptr_cb.rn) 的 `ptr(m)` 展开为 `mptr(m)`，`cb(0)` 展开为 `fnptr(0)`，`icall(f,v)` 实际调用函数并返回 42。两个简写仅用于 r4 named，接受单个参数，原有指令继续可用。原始指针仍要求程序控制有效期和容量，函数指针仍要求调用者匹配签名。
- [线程](../examples/p5_loan.rn) 将缓冲地址交给工作线程，主线程等候后读取 42。`mgetq` 的索引按 64 位元素计，连续两个字使用 0 和 1。
- [整数](../examples/p5_arith.rn) 计算 `9 * 5 - 3`。严格检查成功要求 `integer_result_checked=true` 以及 `return_u64=42`。
- [条件 FFI](../examples/p5_ffi_spec.rn) 在程序运行时读取进程号。编译期检查不会执行外部函数。

## Win64 COFF 与 .rlib

[phase5.ps1](../tests/phase5.ps1) 直接构造小型 ar 档案和 AMD64 COFF 成员。可在该脚本创建的 `bootstrap/out/p5_*` 中查看 `triple.rn`、`sret.rn` 和相应归档。以下路径需替换为本地实际文件。

~~~text
r4 named cap[ffi] rlib_abi[c]
rlib_dep[leaf.rlib] rlib_dep[middle.rlib]
rlib[entry.rlib : entry : uu:u]
:u a=lit[19] b=lit[23] rcall(0,a,b)
~~~

`rlib_dep` 声明候选档案。`rlib` 指定入口档案、符号和调用签名。测试由 entry 跳到 middle，再跳到 leaf 完成相加，验证跨两个归档边界的重定位。链接器处理 AMD64 `REL32` 及其偏移变体，迭代解析依赖。无对应符号、未知重定位、部分越界或容量超限分别返回 `E_RLIB_UNRESOLVED`、`E_RLIB_RELOCATION`、`E_RLIB_FORMAT`、`E_RLIB_LIMIT`。输入上限包括 128 个归档路径、64 个缓存节、64 个缓存外部符号、每次链接队列 128 个重定位项，代码暂存区限制为 2,000,000 字节。仅链接受信任的本地二进制。

~~~text
r4 named cap[ffi] rlib_abi[c] rlib[pair.rlib : pair : uuu:u]
:u n=lit[16] buf=mnew(n) msetlen(buf,n)
   a=lit[19] b=lit[23] r=rcall_sret(0,buf,a,b)
   z=lit[0] k=lit[1] l=mgetq(buf,z) h=mgetq(buf,k)
   mfree(buf) add(l,h)
~~~

`rcall_sret` 将缓冲区数据地址插入实际调用的第一参数。例中签名包含隐藏指针和两个整数。调用者负责缓冲大小、对齐、布局和外部函数约定。编译器没有从 Rust 类型元数据推导聚合返回布局。

`rlib_abi[c]` 使链接器精确匹配符号。`rust_v0` 和 `rust_legacy` 用于筛选符号命名，支持部分路径查找。未知值或重复声明会报 `E_RLIB_ABI`。路径启发式可能有歧义，优先使用精确名称。[Rust Reference 的 ABI 说明](https://doc.rust-lang.org/reference/items/external-blocks.html#abi) 明确指出原生 Rust 调用约定缺少稳定性保证。测试用的两种 Rust 风格长符号均为合成样本。此处没有独立实现任意 Cargo 构建脚本、过程宏、泛型单态化或 libstd、CRT 的完整传递闭包，无法据此判定 serde、tokio 等真实依赖树已经兼容。

## 证明和检查结果如何使用

| 命令 | 成功条件和边界 |
|---|---|
| `prove --verify-compiler` | `TESTED` 表示内置有限测试完成。检查若干整数恒等式、优化样例、机器码字节和调用栈帧模式。`test_cases=119` 是当前内核计数，不能当成 119 条普适定理。 |
| `prove --e2e` | `CHECKED` 表示默认和优化两次生成，函数计数和 PE 结构检查通过。栈帧检查寻找入口与恢复序列，扫描计数是启发式统计，无法建立所有路径的 RSP 平衡。`semantic_proof=false`。 |
| `prove --e2e --require-result` | 对单入口 `r4 named :u` 的部分 `lit/add/sub/mul` 直线程序，独立求值源表达式，并解释默认、优化产物中受支持的 x86-64 指令，三者需一致。最多 256 个源值，依赖当前代码生成的栈帧、栈槽及部分寄存器模式。无法解释时拒绝并报 `E_TV_UNSUPPORTED`。 |
| `prove --e2e … --allow-cap=ffi` | 仅在显式 `ffi_spec[编号:参数:返回]` 下支持有限检查，例 `ffi_spec[0::u]` 和 `ffi_spec[1:uu:u]`。编号 0–31，参数 0–32 个 `u`，返回 `u`。校验声明、重复编号、覆盖和 named `xcall` 参数个数。仍需信任外部实现、声明的类型及副作用。 |
| `prove` 加 `region[nll,conc]` | `scope=declared-events` 只覆盖下文的事件模型。普通循环契约使用[原有验证规则](PROOF.md)。 |

`--e2e` 拒绝含 `asm[`、`rlib[`、`use[`、动态调用、并发区和未覆盖宏的输入。普通 `--e2e` 可以只完成结构检查，需要整数语义的自动化任务应传 `--require-result`。源文件和优化二进制的哈希用于标识输入和输出，证书哈希没有签名或可信时间戳。没有完成所有输入上的编译器语义保持证明。

负例测试提供 `--kernel-fault-test`、`--tv-fault-test`、`--tv-frame-fault`、`--tv-value-fault`。后两项分别破坏内存中的入口模式和默认产物首个立即数，不会运行经过篡改的文件。可在整数示例上核对 `E_TV_X64_MISMATCH` 和 `E_TV_SEMANTIC_MISMATCH`。

## 线程与别名

`region[nll,conc]` 检查具名的 `spawn/join`、锁的持有顺序、锁保护的部分缓冲区访问和显式共享声明。`prove` 先检查降级后的程序，证书绑定原始源文件，包括采用简写的文件。通过 `ptr(work)`、`mptr(work)` 得到的直接别名会关联到源缓冲区。把地址交给线程后，主线程在对应 `join` 之前不得通过这些名称读取、释放或再次移交。等待使用无限超时，失败时退出进程，防止错误地归还所有权。工作线程不终止时主线程可能一直等候。

重复或未知 join、未 join、重入锁、错误解锁、未释放的锁，以及跨多把锁的顺序环均有负例。要求逆序解锁。超出当前模型的部分分支、循环、显式返回、动态调用和外部回调在证明路径会被拒绝。分析以 named 词元和显式事件为基础，仍存在未建模操作，无法追踪任意指针算术、跨函数逃逸、未知回调线程或所有内存访问。`race_free` 必须结合 `scope` 解读。

## 维护索引

当前 [compiler/runec.RuneSys](../compiler/runec.RuneSys) 第一行是 r3 头，函数 0 在第二行。编号仅对应本次自举版本。

| 函数编号 | 位置 |
|---|---|
| 1668–1671 | 简写、FFI 签名和参数数、PE 帧检查 |
| 1672–1675 | 名称表、整数源求值、x86-64 解释、结果对照 |
| 1676–1682 | 指针别名和线程移交、COFF 边界检查、FFI 索引及锁图可达性 |
| 1683–1694 | COFF 节复制、外部符号解析、重定位队列、sret 和链接语法 |
| 1705–1717 | 锁序、线程句柄、并发语法降级和证明入口 |
| 1779–1780 | 编译器有限检查及单次翻译检查的命令入口 |

## 原生回归范围

[矩阵脚本](../tests/phase5_matrix.ps1) 运行 20 组，包括 P5 的 84 项、标准库、后端、借用安全、契约和历史阶段。`phase4 -NativeOnly` 跳过需要 rustc 新建的归档，`rust_parity -NativeOnly` 不启用外部 crate 和联网模式，`phase2` 只对 Rust 表面语法做内部源码映射检查。`diff_rust_std -NativeOnly` 用固定参考值复测 20 项，前 15 个来自第二期差分记录，后 5 个从对应参考表达式独立求值。完整的实时 Rust 差分仍保留为单独的可选测试。原生矩阵无须 Rust 工具链。

本次默认产物为 3,405,824 字节，SHA-256 为 `0DD8571EC3F0D7A0E61809B70B4C8C6D37E77D40D05EC33C8FED45097F7D8194`。额外两轮 `--opt` 自编译产物均为 2,970,624 字节，SHA-256 为 `F3CCF9AA5817C66A6C25510D90FD3F8C79B60FCDE576B6E371D948D98C559A15`。
