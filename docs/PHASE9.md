# RuneSys 第 9 阶段（Phase 9）交付说明

## 1. 交付产物与自举不动点哈希

全部由 RuneSys 自身源码（`compiler/runec.RuneSys`，1,824 行 / 1,823 函数，零 `rustc`、零 `Cargo`、零 Python）自举编译并完成不动点校验：

| 产物 | 字节大小 | SHA-256 | 验证结论 |
|---|---:|---|---|
| `compiler/runec.RuneSys` | `1,277,487` | `959B350A477977735719CEB7EFACD73308C16324F06A3AECA1AFE89480A2BCAE` | 源码基线 |
| Stage-0 `hex0.exe` | `2,048` | `0E752EB4BB48C658BAB308DB088EFDED151DE5989334BE23591892E17C49711C` | 零依赖自举根 |
| 默认自编译 `runec.exe` (`s2 == s3`) | `3,546,112` | `0BAE175BA677C69E4DFECA38EDA9BC7174C601E1009B53924475A08E63111170` | `s2 == s3` 不动点一致 |
| `--opt` 两轮自编译 (`opt2 == opt3`) | `3,091,968` | `59864B9CAD998FBAADD287EDAF9CBEE421DB8F9A5A930D86846D550E6B879021` | `opt2 == opt3` 不动点一致 |
| `prove --verify-compiler` | 119 项内核检查 | `3709015984821b7cd7e00697509af5221c599a2589499a67e3c826d864dc5280` | `TESTED` (`finite-kernel-tests`) |

## 2. 第 9 阶段新增核心能力与实测结果

### 2.1 堆间接存取、跨函数逃逸与回调指针来源追踪（`fn 994` / `fn 995`）
- 在 1,024-bit 指针来源位集合中新增对 `mwq`/`mrq`、`pwq`/`prq`、`call`、`xcall`、`icall` 的传播规则；采用两级标记（`has_bitset=1` 表示指针派生，`has_bitset=2` 表示通过 `mwq`/`pwq` 写入过指针的容器），在拦截释放后使用（UAF）的同时避免对普通整数 `prq` 产生误报。
- 正例：`examples/p9_heap_escape.rn`、`examples/p8_cell_origin.rn` 经 `--opt` 编译运行均返回 `42`。
- 反例：`mwq/mrq`、`pwq/prq`、`call` 跨函数逃逸、`icall` 回调逃逸的 4 类 UAF 均被 `check` 拒绝并报错 `E_MIR_INVALIDATED`。

### 2.2 全 Crate 全称量化 Trait 约束（`require_all[Req:Target]`，`fn 1529` / `fn 1533` / `fn 1591`）
- 新增 `require_all[Req:Target]` 指令（支持具名 Trait 重写与链式关联类型约束），在 `super`/`blanket`/`blanket_item` 不动点收敛后遍历 crate 内全部 64 个接收类型，验证 $\forall T \in \text{crate}.\; T:\text{Req} \implies T:\text{Target}$。
- 正例：`examples/p9_trait_forall.rn`（双接收类型 + 链式关联类型传播 + `require_all[Source:Sink=u+Map=@Sink]`）经 `--opt` 编译运行返回 `42`。
- 反例：接收类型 1 缺失目标 impl 或关联类型不匹配（`b != u`）均触发 `E_TRAIT_BOUND`。

### 2.3 操作系统级异步运行时原语验证（`examples/p9_async_os.rn`）
- 纯 RuneSys 零依赖原生示例整合：Win32 单调时钟与系统定时器（`GetTickCount64` + `Sleep`）、显式 OS 事件 `Waker`（`CreateEventA`/`SetEvent`/`WaitForSingleObject`/`CloseHandle`）+ 堆固定任务帧（`mnew`/`mptr`）、真实 OS 多线程执行（`tspawnos`/`tjoin`）以及 Windows 内核 IOCP 完成端口（`iocpnew`/`iocppost`/`iocppoll`/`iocpclose`），运行返回 `42`。

### 2.4 源码仿射等价 + x86-64 结构翻译校验端到端证明（`prove --equiv-affine-e2e`，`fn 1820` / `fn 1821`）
- 在全输入 $2^{64n}$ 仿射基等价证明之后，直接将 IR 编译为 x86-64 PE 并执行 x86-64 结构翻译校验（`call(1690)` + `call(1754)` + `call(1807)`），输出 `method="affine-basis+x64-tv"`、`scope="source-affine+x64-structural"` 以及 `source_sha256` / `binary_sha256`。
- 正例：`examples/p8_affine_const.rn` 返回 `PROVED`；反例返回 `E_EQUIV_COUNTEREXAMPLE`。

## 3. 如实边界声明（生态与理论边界）
1. **Rust / C++ 标准库移植现状**：**尚未完整移植**。当前 `std/` 包含 121 个 RuneSys 原生模块（794 个签名，覆盖核心集合、迭代器、通道、OS/FS/网络原语），不等同于完整 Rust `std` 或 C++ STL（如完整泛型分配器、完整正则/格式化/本地化、C++ 异常与模板元编程体系等）。
2. **Rust 第三方库（crates.io）兼容性**：**尚不能直接编译或兼容任意 crates.io 第三方库**。当前 COFF `rlib_dep` 支持链接符合 REL32 符号规范的 AMD64 `.obj`/`.rlib` 单元，但不具备完整的 Cargo/rustc ABI、过程宏（proc-macro）、完整 `libstd` 及任意 crate 依赖图解析能力。
3. **剩余高阶能力边界**：
   - Trait 求解器仍以 64 Trait / 64 接收类型有界矩阵为基础，尚未达到 Rust 图灵完备的任意深度高阶生命周期量化（`for<'a>` HRTB）与跨 crate 孤儿规则。
   - 指针来源追踪为静态 1,024-bit 位集合保守近似，尚未覆盖任意别名图下的精确字段敏感堆别名分析与外部 DLL 内部任意回调状态机。
   - 异步运行时已具备真实 OS 定时器、事件 Waker、OS 线程与 IOCP 原语，但尚未封装为类似 Tokio 的通用工作窃取多线程调度器与任意 `Pin<Box<dyn Future>>` trait object 体系。
   - `prove --equiv-affine-e2e` 覆盖纯仿射子集的全输入源码等价与 x86-64 结构翻译校验，尚未达到 CompCert/CakeML 级别的全语言（含堆、并发、FFI）机械化机器码语义精化证明。
