# 泛型、区域验证与异步任务

下表的能力边界针对独立自举路径。第 4 期 HRTB/有界 GAT/coherence、递归 `box[T]` 与 `catch_unwind`、AVX2 `vpgatherdd`、COFF `.runeir` 对象级 `lto`、TokenStream 过程宏宿主、Rust `.rlib` 直链、`region[nll,conc]` 无竞争证明与 `prove --e2e` 翻译验证见 [第 4 期说明](PHASE4.md)；第 3 期统一 MIR CFG（`runec mir`）、具名 Trait、自动捕获闭包、`rev` 反向迭代与字段部分移动 `smove` 见 [第 3 期说明](PHASE3.md)；第 2 期分支提前返回、迭代器组合、异步帧、Cargo.lock 缓存和可选 Rust 目标见 [第 2 期验收说明](PHASE2.md)。

本页针对普通 r4 程序。独立计算、裸机和 SSE2 使用 [x86‑64 子集](X86.md)。全部检查、特化和调度逻辑由 RuneSys 实现。

## 多类型特化

[poly_multi.rn](../examples/poly_multi.rn) 同时使用二元和三元模板。

~~~text
r4 named
poly[ub,ub] TU:U ret(1) endpoly
:u seven=lit[7] yes=eq(seven,seven) call(2,yes,seven)
~~~

T、U、V 分别来自至多三组类型列表，列表由 u、b、x、m 组成，组内不得重复。按笛卡尔积展开，最后一组变化最快。示例的 0 到 3 号签名为 uu:u、ub:b、bu:u、bb:b。用 `fmt` 检查编号。类型替换针对签名，所有实例仍需通过普通类型检查。当前没有按调用点推导、通用 trait 约束或 C++ 偏特化。

## 联合体与可控 ABI 布局

除了 `rec[...]` 之外，现在新增共享同一记录表（`rsize`、`fget`、`fset`）的 `union[...]` 和 `repr[...]` 声明：

- `union[s0,s1,...]`：字段大小取 `{1,2,4,8}`，全部字段偏移为 `0`，总大小为最大字段宽度。
- `repr[packed:s0,s1,...]`：按 `align=1` 紧凑排列，无填充字节。
- `repr[C:s0,s1,...]`：按字段自然宽度对齐，尾部对齐到最大字段宽度。
- `repr[align=N:s0,s1,...]`：`N` 为 `{1,2,4,8,16,32,64}` 的 2 次幂，字段自然对齐且尾部对齐到 `max(max_field_align, N)`。

紧凑 `r4` 与 `r4 named` 均支持这些头部声明。`r4 named` 中可使用 `rsize(0)`、`fget(0,0,p)`、`fset(0,0,p,v)`，紧凑形式使用 `rsize0`、`fget00p`、`fset00pv`。

## 按调用点泛型单态化与 Trait 约束

在 `r4 named` 中新增 `gfn` 模板与 `gcall` 调用点展开（在 `poly[` 与命名展开之前执行，与 `region[checked]`、`region[nll]` 及 `--opt` 兼容）：

~~~text
r4 named cap[ffi] rec[8] trait[0:1]
u:u x=fget(0,0,0) c=lit[10] add(x,c)
impl[0:0:0]
gfn[id:T] T:T ret(0) endgfn
gfn[apply:T|0] m:u p=mptr(0) tcall(0,0,T,p) endgfn
:u
l8=lit[8] l42=lit[42]
a=gcall(id,u,l42) b=gcall(id,u,l42)
buf=mnew(l8) bp=mptr(buf) fset(0,0,bp,l42)
r=gcall(apply,0,buf) mfree(buf) lit[0]
~~~

- 相同 `(模板名, 类型实参)` 自动去重，仅生成一份具体函数。
- `gfn[name:T|traitId]` 在编译期核对是否存在对应的 `impl[traitId:typeSpec:...]`；缺失时以 `E_TRAIT_BOUND` 拒绝编译。
- `tcall(traitId,methodId,T,...)` 展开后由既有后端静态去虚化为直接 `call rel32`。

## `lang4` 高级语言语义（`r4 named`）

在 `r4 named` 中新增可直接使用的具名聚合、枚举、常量、类型别名、多 Trait 约束与二元泛型：

- `struct[Name:f0:s0,f1:s1,...]` 与 `struct[C|packed|align=N:Name:f0:s0,...]`：分别降级到 `rec[...]` / `repr[...]`，配套 `ssize(Name)`、`sget(Name,field,ptr)`、`sset(Name,field,ptr,val)`；未知结构体或字段报 `E_STRUCT_FIELD`。注：`region[nll]` 头部当前尚未接入 `rec[...]`，因此 `struct[...]` 可配合 `def`/`--opt` 使用，`const`/`enum`/`type` 可直接配合 `region[nll]` 与 `--opt` 使用。
- `enum[Name:Var0,Var1=VAL,...]` 与 `etag(Name,Var)`：支持顺序编号及显式 `=VAL` 判别值，未知变体报 `E_ENUM_VARIANT`。
- `const[NAME=VAL]` / `const(NAME)` 与 `type[Alias=Base]`：编译期常量替换（未知常量报 `E_CONST_UNKNOWN`）及签名/`gcall` 类型别名展开。
- 多 Trait 约束 `gfn[name:T|0+1+...]`：编译期逐项检查全部 `+` 分隔 Trait 实现，缺失任一项即报 `E_TRAIT_BOUND`。
- 二元泛型 `gfn[name:T,U]` / `gfn[name:T,U|tid]` + `gcall(name,tyA,tyB,...)`：按 `(name, tyA, tyB)` 单态化并自动去重。

## 所有权、NLL 借用推导与跨函数验证

~~~powershell
.\runec.exe prove examples/region.rn --allow-cap=ffi
.\runec.exe build examples/region.rn -o build/region.exe --allow-cap=ffi
.\build\region.exe
~~~

`region[checked]`（[region.rn](../examples/region.rn)）保持显式 `unb` 语义不变；新增 `region[nll]` 模式提供非词法作用域借用结束推导：

1. 在 `region[nll]` 下，编译器先扫描当前函数的最后使用位置（进入循环之前已经存在并在循环中使用的借用保守延长至对应 `end`，本轮内部新建的借用可提前结束），在后续指令冲突检查前自动释放已过期的 `bsh`/`bmut` 借用，无需手写 `unb`。借用仍活跃时冲突 `bmut`/`mfree` 仍报 `E_REGION_BORROW`，遗漏释放仍报 `E_REGION_LEAK`。`prove` 报告额外输出 `"nll":true`。
2. 两种区域模式现均接受 M2 动态越界保护缓冲操作（`mgetb/w/d/q/bs/ws/ds/fs/fd`、`msetb/w/d/q/fs/fd`、`mcopy`、`mfill`、`ydotpd`、`yaxpypd`、`ydotpdo`、`yaxpypdo`）以及完整原子原语（`acas`、`axadd`、`axchg`、`mfence`、`aload`、`astore`、`axsub`、`aand`、`aor`、`axor`、`apause`、`asfence`、`alfence`），核对读写借用权限并在 `prove` JSON 中分别统计 `"dynamic_bounds_guards"` 与 `"atomic_ops"`。
3. **内存安全加固（`opt2`）**：安全模式下（`region[checked]` / `region[nll]`）默认拒绝裸指针与非托管堆指令（`prb/w/d/q`、`pwb/w/d/q`、`halloc`、`hfree`）并报 `E_REGION_UNSAFE_PTR`，`prove` 报告输出 `"raw_ptr_blocked":true`；仅显式声明 `region[checked,unsafe]` 或 `region[nll,unsafe]` 时允许。同时拦截 `mcopy`/`yaxpypd`/`yaxpypdo` 的重叠别名（`E_REGION_ALIAS`），并对经由 `mptr` 派生的原子操作追踪所有权来源（释放/移动/解借用后执行 `aload` 等会拒绝并返回 `E_REGION_FREED`/`E_REGION_MOVED`/`E_REGION_RELEASED`）。
4. 两种模式均可直接配合 `--opt` 构建；完整 12 类漏洞拦截与代码生成校验见 `.\tests\safety_suite.ps1`。

## 多重重借用、条件返回借用、生命周期与析构（Rust 对齐扩展）

在 `r4 region[nll]` / `r4 named region[nll]` 中新增：

1. **多重共享重借用**：允许从活动 `bmut` 创建多个只读子借用（`s1=bsh(r) s2=bsh(r)`）。子借用存活期间写入或移动父引用仍报 `E_REGION_BORROW`；全部子借用末次使用后父引用自动恢复可写。`prove` 报告新增 `"reborrows"` 计数。
2. **条件多参数返回借用**：`mmb:m bsh0 bsh1 if2 ret3 end bsh1` 类函数会在 `hir` JSON 中记录 `"borrow_mask":3,"borrow_kind":"shared"`（跨两层及多分支合并）。调用方释放任一可能被引用的输入参数都会报 `E_REGION_BORROW`。
3. **显式生命周期契约与多生命周期 outlives**：支持 `life[a,b:a]`、联合返回 `life[a,b:a+b]` 与传递 outlives 链 `life[a,b,c;a>b,b>c:c]`（编译器求传递闭包）。违反契约报 `E_REGION_LIFETIME`；`prove` 报告输出 `"lifetime_contracts"` 计数。
4. **MIR 跨分支所有权与移动汇合**：`if`/`else` 入口保存外层所有者状态并在 `else` 恢复，在 `end` 处执行格汇合——双分支均合法消费（如 `then` 移动并释放、`else` 直接释放）允许通过并在 `prove` 报告输出 `"branch_joins"`；汇合后再次使用报 `E_REGION_MOVED`/`E_REGION_FREED`，单侧非对称消费或循环内消费外层所有者报 `E_REGION_SCOPE`。
5. **泛型带字段结构体、安全字段读写与自动析构**：支持 `gstruct[Box:T:val:T,tag:8]` 及二元 `gstruct[Pair:T,U:first:T,second:U]` 按需单态化（`Box<u32>`、`Pair<u16,u64>`），未知类型/参数个数报 `E_STRUCT_GENERIC`，未知字段报 `E_STRUCT_FIELD`；支持泛型 `drop_impl[Box:0]` 自动继承及特化覆盖。在 `region[nll]` / `region[checked]` 中，`sget`/`sset`/`ssize` 对 `struct[...]` 与 `gstruct[...]` 均自动降级为带动态越界检查的 `mgetb/w/d/q` 与 `msetb/w/d/q`（零裸指针，`raw_ptr_blocked:true`）。`own(sz, dropFn)` 与 `own_struct(...)` 在 `prove` 报告输出 `"drop_sites"` 计数。

## 完整 Trait 求解扩展

在 `r4 named` 中新增：

1. **Trait 默认方法**：`default[traitId:methodId:fnId]` 与 `impl[traitId:typeSpec:m0,_]`（`_` 占位自动选用默认实现，可显式覆盖）。未提供实现且无默认实现时拒绝编译并报 `E_TRAIT_DEFAULT`。
2. **Blanket 关联类型**：`blanket_item[traitId:itemIdx:ty]`、`A<traitId>` / `B<traitId>` 模板签名占位符与 `assoc(traitId,typeSpec)` 关联类型展开；缺失关联类型报 `E_TRAIT_ITEM`。
3. **二元多 Trait 约束**：`gfn[mix:T|0+1,U|2]` 支持同时对两个类型参数分别校验多条 Trait 约束，任一参数缺失实现均报 `E_TRAIT_BOUND`。

## 协作式执行器

[可读源码](../tools/executor.named.rn) 经 fmt 得到 [std/executor.rn](../std/executor.rn)。示例见 [executor.rn](../tests/executor.rn)。入口使用 `r4 named cap[ffi] use[std/executor.rn]`，先用 mnew 分配，再用 msetlen 设定至少 32 + 64 × capacity 字节。缓冲区由调用者独占并保持有效，结束后释放。

| mcall 编号 | 参数 | 语义 |
|---|---|---|
| 0 | m,capacity | 初始化 1 到 65535 个记录，成功返回 1。不在仍持有旧句柄时重新初始化 |
| 1 | m,id | 内部查询，返回记录偏移，找不到为 0 |
| 2 | m,id | 0 无效，1 可运行，2 等待唤醒，3 睡眠，4 完成，5 已取消，6 等待前置任务 |
| 3 | m,fnptr,arg,parent | 创建任务，0 失败，parent 为 0 或已存在任务 ID。等待前置任务成功后才运行 |
| 4 | m,id,action | 1 唤醒挂起任务，5 取消未结束的任务。成功返回 1 |
| 5 | m,now | 调用者提供单调时间，轮转扫描，至多轮询一个可运行任务，返回其 ID。时间倒退或未轮询时返回 0。扫描时传播取消 |
| 6 | m,id | 读取已完成任务的 62 位结果。返回 0 时结合状态判断 |
| 7 | m,id | 回收终态记录。有等待方时拒绝。复用槽位会更换代际编号，旧句柄失效 |

受信任的 `uuu:u` 回调接收 arg、从 0 开始的轮询序号和 now。低两位表示挂起 0、让出 1、定时 2、完成 3。定时返回 `4*delay+2`，完成返回 `4*value+3`。时间相加溢出会取消任务。回调必须快速返回，不可重入或并发修改执行器。调用方负责继续驱动 step 和发出唤醒。该模块不提供语言级 async/await、跨线程 waker 或系统异步 I/O。

## 参数借用与工具入口

`m` 形参可用 `bsh` 和 `bmut` 借用。重叠读写或释放传入缓冲会被拒绝。`runec hir examples/loans.rn --allow-cap=ffi` 可查看每个借用节点的 `loan_last_use`。相关 [结构输出、本地包、宏与可选 Cargo 工作区](OPT5.md) 都有原生回归。

## 验收边界

| 方向 | 已可实跑 | 尚缺 |
|---|---|---|
| x86‑64 | 常规 `r4 --opt` 统一优化后端（K=7 Chaitin-Briggs / K=10 GPR、`imm32` 着色裁剪、cell 提升、`eq/lt->not->brf/if` 融合、VEX `f64`/`f32`、XMM 专用活跃区间分配器 + XMM RMW 直写融合、通用 CRC‑32 `LoopIdiomRecognize` + epilog 后 16B 对齐 LUT、`opt4` 循环越界检查外提 BCE + 跨函数/跨模块小函数内联 + 计数 `f64` 4 路 AVX2+FMA3 自动向量化、`opt5` 整数映射、扩宽归约、固定跨步与受限大函数内联），独立计算 PE、Linux ELF、BIOS 启动（含 `cli`/`sti`/`rcr3`/`wcr3`/`inb`/`outb`），SSE2/AVX2/FMA3 与 8 条 AVX‑512 EVEX ZMM 编码校验，多架构 ELF64/Mach-O64/RV32/RV64 镜像头核验 | 非固定跨步、复杂控制流与对象级 LTO、fat-ptr `[rcx]` 热循环重载消除、AVX‑512 实机运行（当前 CPU 不支持）、普通应用跨系统运行、UEFI、本机未装 QEMU 导致 `kernel_os.rn` 尚未在 QEMU/实机引导 |
| 类型 | 三参数 `poly[`、按调用点 `gfn`/`gcall`（含二元多 Trait `gfn[mix:T\|0+1,U\|2]`/`E_TRAIT_BOUND`）、Trait 默认方法 `default[t:m:fn]`（`_` / `E_TRAIT_DEFAULT`）、`blanket_item` 关联类型 `A<tid>`/`assoc(t,ty)`（`E_TRAIT_ITEM`）、静态 `tcall` 去虚化、`gstruct[Name:T[,U]:...]` 泛型带字段结构体（`E_STRUCT_GENERIC`）与 `struct`+`drop_impl`+`own_struct`（含 `region[nll]` 安全 `sget`/`sset`）、`enum`/`etag`、`const`、`type`、`rec`/`union`/`repr[packed\|C\|align=N]` | 通用类型推导、HRTB/GAT、跨 crate 一致性（coherence）、任意嵌套递归泛型结构体析构胶水、C++ 偏特化与异常展开 |
| 内存与并发 | `region[checked]` / 端到端 `region[nll]`（MIR 跨分支移动/释放汇合 `branch_joins`、多重重借用 `reborrows`、条件多参数返回借用 `borrow_mask`、`life[a,b,c;a>b,b>c:c]`/`life[a,b:a+b]`/`E_REGION_LIFETIME`、`own(sz,dropFn)` 与泛型 `drop_impl`、`region[*,unsafe]`、`E_REGION_UNSAFE_PTR`、别名拦截、原子 UAF 拦截、`dynamic_bounds_guards`、`atomic_ops`）、`std/arc.rn`、线程接口与协作轮询 | 通用 MIR 任意部分字段移动路径、任意隐式生命周期推导、多线程数据竞争证明、语言级 `async/await` 降级与多线程任务窃取 |
| 证明 | 仿射、有限域、区域（含 NLL、跨分支汇合、重借用、条件返回借用、生命周期传递闭包、析构点、裸指针封锁、动态保护与原子计数）和 x86‑64 布局检查 | 一般程序正确性、库契约覆盖、独立证书检查、后端语义保持 |
| 库与生态 | 118 个标准库模块、766 条 `API.csv` 签名、64/64 Rust `std` 模块名映射与 15 项 Rust 差分测试；原生 SemVer 2.0 解析、传递 `Rune.toml` DAG 菱形统一（`E_RUNE_CONFLICT`）、成环检测（`E_RUNE_CYCLE`）、`dep/feature` 校验（`E_RUNE_FEATURE`）、原生 WinHTTP TLS 下载器 [rune_https.rn](../tools/rune_https.rn) + [registry.ps1](../tools/registry.ps1)（`-UseNative`/`-CratesIo`，`E_REGISTRY_HASH`）、[interop/crates](../interop/crates)（`itoa`/`semver`/`unicode-width`/`adler2`）与 [interop/crates_eco](../interop/crates_eco)（`Rune.toml` `[rust-crates]` 自动化桥接 `serde`/`serde_json`/`rayon`/`regex`）+ [crate.ps1](../tools/crate.ps1)（`-FromManifest`/`-EmitBindings`/`-InitAdapter`） | 完整 Rust HIR/Trait/生命周期/过程宏 TokenStream 宿主、无 C/Win64 `cdylib` 适配器的原生 Rust ABI 直接链接 |

运行 `.\tests\rust_parity.ps1`（加 `-WithNetwork` 含本机回环 HTTP 仓库测试）、`.\tests\systems.ps1`、`.\tests\p0_suite.ps1`、`.\tests\p1_suite.ps1`、`.\tests\p2_arch.ps1`、`.\tests\diff_rust_std.ps1` 与 `.\tests\safety_suite.ps1` 检查正反例、P0/P1/P2 特性、Rust 对齐语义、12 类内存安全漏洞拦截、执行器、向量、多架构产物与 Rust 差分行为。模块数、测试用例数和微基准都不能换算成语言兼容率。
