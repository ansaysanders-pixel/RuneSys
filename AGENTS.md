# RuneSys 应用编程入口

调用第三方 Rust crate 时先看 [RUST_CRATES.md](docs/RUST_CRATES.md)。在 `Rune.toml` 的 `[rust-crates]` 写依赖，用 `rune-bind search` 查路径和参数，在源码写 `rust[路径](参数)`，再用 `rune-bind build` 生成 exe。路径报告“不能直接调用”时，运行 `rune-bind glue Rune.toml "路径"`，按输出的要求只替换 `glue/src/lib.rs` 中对应 `<rune-glue 名称>` 标记之间的内容，再运行 `rune-bind glue-check Rune.toml`，直到列出 `rust[glue::名称](参数)`。没有现成 API 时用 `glue::名称 --want "用途"`。不要使用 `engine/crates_compat` 代替真实 crate。回归入口为 `.\tests\p15_rune_bind.ps1`。

第 7 期见 [类型化 MIR 与原生编译](docs/PHASE7.md)。对含模块、FFI 或异步的 r4 程序也可先运行 `runec mir examples/p7_join.rn --allow-cap=ffi`。看 `type` 和与 `uses` 对应的 `use_types`。遇到 `E_MIR_INVALIDATED`，检查释放或移动后仍在使用的缓冲区、切片和指针。见[关联类型](examples/p7_project.rn)、[循环清理](examples/p7_guard.rn)、[竞速](examples/p7_race.rn)与[汇合](examples/p7_join.rn)。验证仿射整数恒等式用 `runec prove --equiv-affine examples/p7_affine.rn`。回归入口为 `.\tests\phase7.ps1` 与 `.\tests\phase5_matrix.ps1`。

第 6 期见 [PHASE6.md](docs/PHASE6.md)。普通标量程序可直接运行 `runec mir examples/p6_bits.rn`，看 `uses`、`live_in`、`live_out` 与 `implicit_return`。遇到 `E_MIR_UNINIT` 时，在分支前初始化 `cell`，分支中 `store`，汇合后 `load`。组合约束见 [Trait](examples/p6_traits.rn)，作用域清理见 [defer](examples/p6_defer.rn)。单任务异步优先用 [block_on](examples/p6_async.rn)，使用逻辑时间。手工轮询的帧新增 8 字节，始终用 `async_frame_size`。只含按位与、或、异或和常量的两段编号函数可运行 `runec prove --equiv-bits examples/p6_equiv.rn`，证明仅覆盖源码等价性。运行 `.\tests\phase6.ps1` 和 `.\tests\phase5_matrix.ps1` 复测。

第 5 期先看 [PHASE5.md](docs/PHASE5.md)。r4 named 的 `ptr(m)` 和 `cb(0)` 见[指针回调示例](examples/p5_ptr_cb.rn)。向工作线程移交地址后要等 `join` 再访问缓冲区，见[线程示例](examples/p5_loan.rn)。要求对照源表达式和两版 x86-64 返回值时运行 `runec prove --e2e --require-result examples/p5_arith.rn`。仅 `CHECKED` 可能只完成结构检查，`--verify-compiler` 的 `TESTED` 表示有限测试。复测用 `.\tests\phase5.ps1` 和 `.\tests\phase5_matrix.ps1`。

第 4 期自举原生扩展（类型推导 `_` / HRTB / 有界 GAT / 跨模块 coherence、递归 `box[T]` 析构与 `unwind[on]`/`catch_unwind`、AVX2 `vpgatherdd` 与运行时跨步、COFF `.runeir` 对象级 `lto`、TokenStream 过程宏 `expand`、Rust `.rlib` 直链、`region[nll,conc]` 无竞争证明与 `prove --e2e` 翻译验证）见 [PHASE4.md](docs/PHASE4.md) 与 `.\tests\phase4.ps1`。第 3 期自举原生扩展（统一 MIR CFG、独立 Trait 求解、多来源借用与字段部分移动 `smove`、自动捕获闭包与 `rev`、XMM15 跨步聚簇、`gen[dep]` 泛型包）先看 [PHASE3.md](docs/PHASE3.md) 与 `.\tests\phase3.ps1`，示例见 [mir_cfg](examples/mir_cfg.rn)、[named_traits](examples/named_traits.rn)、[auto_iter](examples/auto_iter.rn)、[partial_move](examples/partial_move.rn)。第 2 期看 [PHASE2.md](docs/PHASE2.md)（原生程序 [iter_chain](examples/iter_chain.rn)、[early_drop](examples/early_drop.rn)、[poll_async](examples/poll_async.rn)）。需要 Tokio、Serde 或过程宏时才选 `r4 rust` 和 `.\tools\rust-native.ps1`，它需要 Cargo、rustc 及受信任的依赖，不要把该目标的结果当成自举验证。

第一次接触仓库时，先读本页。编写应用通常只需要这里和目标模块的 [函数编号及示例](docs/MIGRATION.md)。网络、图形和原有模块见 [API 速查](docs/STDLIB.md)。语言的历史设计任务书与 GBNF 描述早期设计，不能当作 r4 的完整语法；除非在改编译器，跳过自举源码。

## Agent 首次定位

先用 `.\runec.exe hir examples/loans.rn --allow-cap=ffi` 查函数、槽类型、操作数、分支和借用末次使用（条件返回借用还会输出 `borrow_mask` / `borrow_kind`）。`hir` 的位置指展开后的程序，`prove` 才会报告验证义务（含 `branch_joins`、`reborrows`、`lifetime_contracts`、`drop_sites`）。入口文件可参考 [参数借用](examples/loans.rn)、[有界宏](examples/proc.rn)、[本地包](examples/workspace/Rune.toml)、[版本与 features](examples/resolve/Rune.toml)。语言支持 MIR 跨分支移动/释放汇合、多生命周期传递 outlives（`life[a,b,c;a>b,b>c:c]` / `life[a,b:a+b]`）、泛型带字段结构体 `gstruct[Box:T:val:T,tag:8]`（`E_STRUCT_GENERIC`）与 `region[nll]` 安全 `sget`/`sset` + `drop_impl` 自动析构；原生包管理支持完整 SemVer 2.0 范围、传递 DAG 菱形统一（`E_RUNE_CONFLICT`）、成环检测（`E_RUNE_CYCLE`）与 `dep/feature` 校验（`E_RUNE_FEATURE`）；本地 HTTP 及原生 WinHTTP TLS 远程下载与 SHA-256 校验见 [tools/registry.ps1](tools/registry.ps1) / [tools/rune_fetch.rn](tools/rune_fetch.rn) / [tools/rune_https.rn](tools/rune_https.rn)（`-UseNative`/`-CratesIo`，`E_REGISTRY_HASH`）；第三方 Rust crate 互操作见 [interop/crates](interop/crates)、[interop/crates_eco](interop/crates_eco)（`serde`/`serde_json`/`rayon`/`regex`）与 [tools/crate.ps1](tools/crate.ps1)（支持 `-FromManifest`、`-EmitBindings` 与 `-InitAdapter`）。普通 r4 开 `--opt` 可用部分整数与固定跨步向量化、跨模块大函数内联。查 [当前差距和例子](docs/OPT5.md) 了解限制、`std/wideint.rn`、锁文件以及可选 Cargo 绑定。复测运行 `tests/rust_parity.ps1`（加 `-WithNetwork` 含回环 HTTP 与原生 SHA-256 下载）、`tests/frontend.ps1`、`tests/opt5.ps1`、`tests/opt5_lanes.ps1` 和 `tests/wide_diff.ps1`。

用 `runec mir examples/x64_update.rn` 检查裸机循环。裸机专用类型有 RAM 地址 `p`、双通道向量 `v`、向量单元 `w` 和不可读取的占位槽 `e`。裸机 `store` 和 `guardlt` 都占一个 `e` 槽。运行 `.\tests\phase7_mir.ps1` 可复算原生 r4 示例的可达性和活跃集。

## 选择 x86‑64 路径

桌面、网络、线程和普通应用用下文的 r4 named，加 `--opt` 可直接启用统一 x86‑64 优化后端（含 K=7 Chaitin-Briggs/K=10 GPR 分配、`imm32` 着色裁剪、`eq/lt->not->brf/if` 融合、`f64`/`f32` XMM 专用活跃区间分配与 XMM RMW 直写融合、通用 CRC‑32 `LoopIdiomRecognize` 自动查表合成 + epilog 后 16B 对齐 LUT、`opt4` 循环越界检查外提 BCE + 跨函数/跨模块小函数内联 + 计数 `f64` 4 路 AVX2+FMA3 自动向量化、cell 提升、VEX/FMA3、AVX2、8 条 AVX‑512 EVEX 编码、原子及受检类型缓冲指令）。独立 CPU 计算用 [标量](examples/x64_update.rn)、[SSE2](examples/x64_simd.rn) 和 [数组](examples/x64_array.rn)。不依赖 Windows 的入口用 [kernel.rn](examples/kernel.rn) 与 [kernel_os.rn](examples/kernel_os.rn)（含裸机 `cli`/`sti`/`rcr3`/`wcr3`/`inb`/`outb`）。先看 [格式约束](docs/X86.md)，不要在 bare 子集中混用 DLL 或 use。泛型（`poly[` 与 `gfn`/`gcall`+二元 `gfn[f:T,U]`+多 Trait `gfn[f:T|0+1]`/`E_TRAIT_BOUND`）、具名 `struct`/`ssize`/`sget`/`sset`、`enum`/`etag`、`const`、`type`、`union[]`/`repr[]`、受检借用与端到端 `region[nll]` / `region[nll,unsafe]`（无需手写 `unb` 或 `move`，拦截 `E_REGION_UNSAFE_PTR`、重叠 `mcopy`/`yaxpypd` 别名、`mptr` 原子 UAF 与原子统计）、协作轮询见 [系统编程](docs/SYSTEMS.md)。标准库现有 118 个模块、766 条 `docs/API.csv` 索引（映射全部 64/64 Rust `std` 模块名，新增 `sha512`/`chacha20`/`lz77`/`csv`/`bigint`/`matrix`/`wideint`）。用 `.\tests\systems.ps1`、`.\tests\p0_suite.ps1`、`.\tests\p1_suite.ps1`、`.\tests\p2_arch.ps1` 与 `.\tests\safety_suite.ps1`（45 项安全与代码生成检查）核对系统、内存安全漏洞拦截与多架构行为，用 `.\tests\library.ps1` 与 `.\tests\diff_rust_std.ps1` 核对标准库及 15 组 Rust 差分，用 `.\tests\compare_apps.ps1` 运行多应用 Rust 性能对照。

## 写 App 先用 r4 named

从 [边牧桌宠](examples/collie.rn) 或 [命名槽文档](docs/DESKTOP.md) 开始。只要有 runec.exe 就能运行，不需要自己造生成器。需要透明桌宠时复用 std/desktop.rn 的 2 号函数，避免在工作线程上绘制后又被主窗口覆盖。

~~~text
r4 named :u z=lit[0] one=lit[1] c=cell(z) store(c,one) v=load(c) sub(v,one)
~~~

~~~powershell
.\runec.exe check examples/collie.rn --allow-cap=ffi
.\runec.exe build examples/collie.rn -o collie.exe --allow-cap=ffi
if ($LASTEXITCODE -eq 0) { .\collie.exe }
~~~

`store` 占一个 u 槽，`cell` 产生 c，`load` 产生 u。named 直接用名字引用，数字形参从 0 开始。`fmt` 可导出紧凑编号。`SetPixel` 属于 gdi32.dll。E_FFI_EXPORT 时修正 DLL 和函数名，不要塞占位导入。`.\tests\agent.ps1 -Desktop` 复测两种构建。已有编号源码保持可用。证明嵌套循环与小范围乘法看 [proof_grid.rn](examples/proof_grid.rn)。

## 可以直接交给另一个模型的提示词

> 在 RuneSys 仓库根目录工作。先读 AGENTS.md。按目标选择一个已运行的示例，用 r4 写原生 Windows 程序。先核对函数签名、模块和 DLL 导入编号。应用优先写 r4 named，使用 fmt 检查展开结果。逐次运行 check、build、实际 EXE，检查退出码和可观察结果。没有运行的部分明确说明。只授予所需能力，调试时不要执行来历不明的 FFI。

## 从能运行的例子开始

Windows PowerShell 下在项目根目录执行。源码用 ASCII、无 BOM、空白分隔，换行可用。路径尽量使用相对路径，尤其在目录名含空格时。

~~~powershell
# 缺少 runec.exe 或编译器源码有改动时，先运行这一行
.\bootstrap\verify.ps1 -BuildOnly
New-Item -ItemType Directory -Force build | Out-Null
.\runec.exe check examples/gui_net.rn --allow-cap=ffi
.\runec.exe build examples/gui_net.rn -o build/gui_net.exe --allow-cap=ffi
.\build\gui_net.exe
~~~

要看纯计算，用 `r1 x:u sum0` 加 `runec eval`。需要循环、网络、GDI 或模块时选 r4。最小 r4 程序是 `r4 :u lit[0]`。这里的最后一个函数是入口，返回值是退出码。应用用 `:u`，读命令行显式声明 `cap[cli]` 并用 `argc`、`argv`，不要假定系统会把命令行数字传给 `u:u`。用 `--allow-cap=ffi,io` 对应声明的 `cap[ffi,io]`。只在编译成功后运行本次产物。

## 先查库，再写契约

直接用 `Import-Csv docs/API.csv | Where-Object name -eq 'checked_add'` 查模块、函数号、签名、原生用例。新模块的容量要求和缺失能力见 [迁移表](docs/MIGRATION.md)。不要假定 Rust 或 C++ 接口可以原样导入。

对可验证的纯循环，先看 [计数](examples/proof_count.rn) 和 [带前提的加法](examples/proof_add.rn)。将 `total[loop]` 放在 r4 后，给出 uinv、rank、returneq。运行 `.\runec.exe prove examples/proof_add.rn`，核对退出码、PROVED、termination 和源码哈希。check 和 build 也会强制验证这类契约。NOT_PROVED 时查 [验证规则](docs/PROOF.md)，保留用户要求的保证。普通程序编译成功不能当成证明。验证、生成 EXE、标准库回归均不需要 Python。

## 写代码时的六条规则

1. 每个函数从槽 0 重新编号，形参先占槽。`uu:u add01` 的两个输入是 0 和 1，和在 2。`u` 是 r4 的 64 位无符号字，`b` 布尔，`x` 只读字节切片，`m` 可变缓冲，`c` 可变单元。常量用 `lit[42]`，字符串用 `bytes[4f4b00]`。
2. 普通指令各占一个新槽，包含 `store`、`mset`、`msetlen`、`mfree`、`out`。控制词 `loop brf if else end ret` 不占槽。分支两侧都参与静态编号，别在另一条路径读未执行的结果。最后一个值也要与返回类型一致。必要时在显式 `ret` 后补 `lit[0]`。
3. 0–9 直接写，10 起每个编号独立加括号。`mset(12)(15)(17)` 将槽 17 的低字节写到槽 12 的缓冲，偏移取槽 15 的值。`mnew` 预留容量，先用 `msetlen` 设置有效字节数再索引。循环可反复使用同一组槽，用 `cell/load/store` 保存变化的状态。
4. `loop ... brf条件 ... end` 在布尔条件为假时退出，真时继续。`lt01` 表示槽 0 小于槽 1。布尔条件不要用整数替代。每个循环要有能到达的退出条件，检查 0、1 和多次迭代。
5. `call` 的第一个编号是本文件函数号，随后才是参数。`use[std/numeric.rn]` 从当前工作目录解析，跨文件用 `mcall模块号函数号参数槽...`。例如 `r4 use[std/numeric.rn] :u lit[48] lit[18] mcall0001` 返回 6。多个 use 按本文件出现顺序编号，模块内部从自己的 0 开始。`pub[0]` 可限制导出。用 `runec fmt` 检查展开结果。
6. 单个文件中各 `ext[DLL:函数,函数]` 的函数号连续累加。`xcall` 只有函数号和实参槽，没有参数个数。主文件的导入排在前面，链接器会重定位库内编号。Win64 整数和指针的前四项走 RCX、RDX、R8、R9，其余走栈。上限 32 项，签名与参数数目由调用者核对。浮点另见 examples/r4_p5_float_ffi.rn。字符串要有结尾零，W 接口用 UTF-16LE 双零，`sptr` 取切片数据地址，`mptr` 取可写缓冲地址。DWORD 和 Winsock 的 int 返回值按低 32 位判断，SOCKET 则按指针宽度判断。

## 不用手算槽号

可选的 PowerShell 工具使用系统自带功能。每行一条，首行写声明，形参名为 p0、p1 等，编号前加 #，例如 `g = mcall #0 #0 a b`。见 [gcd.slots](examples/gcd.slots) 和 [buffer.slots](examples/buffer.slots)。这个小工具只做名称替换和编号，类型与能力仍以 runec 为准。原始 .rn 不支持这些别名或 // 注释。

~~~powershell
.\tools\slots.ps1 examples/buffer.slots | Set-Content -Encoding ascii build/buffer.rn
.\runec.exe check build/buffer.rn --allow-cap=ffi
.\runec.exe build build/buffer.rn -o build/buffer.exe --allow-cap=ffi
.\build\buffer.exe
$LASTEXITCODE
~~~

| 任务 | 最少需要读的文件或运行的命令 |
|---|---|
| GUI、后台联网、用户关闭 | [gui_net.rn](examples/gui_net.rn)，标题显示 HTTPS 状态或失败 |
| 解析域名、发 GET、收字节 | [http_get.rn](examples/http_get.rn)，`--allow-cap=ffi,io`。分配 WSADATA 至少留 512 B 的示例空间，另备 sockaddr 和响应缓冲。仅拿到 socket 不能说明已连接 |
| 画图、音调 | [gdi_probe.rn](examples/gdi_probe.rn) 隐藏窗口验证，篇幅更短。[beep.rn](examples/beep.rn) 两个实参，运行会发声 |
| 证明 | [形式验证](docs/PROOF.md)，先检查契约所覆盖的行为 |
| 回归 | `.\tests\native.ps1`，加 -Desktop 和 -Loopback 需要 Windows 桌面和本机回环网络。原生证明和库回归用 `.\tests\proof.ps1` 和 `.\tests\library.ps1` |

遇到 E_SLOT_OOB、E_ARG_TYPE，先从当前函数签名重数到失败指令。遇到 E_ARITY，核对函数号与实参数。E_CAP_DENIED 看命令行授权，E_CAP_UNDECLARED 看源码头。修改编译器后先做 -BuildOnly 和针对性测试。完整 verify.ps1 会清理 bootstrap/out 并运行 GUI、包仓库等集成项目。
