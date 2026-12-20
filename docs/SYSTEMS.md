# 泛型、区域验证与异步任务

本页针对普通 r4 程序。独立计算、裸机和 SSE2 使用 [x86‑64 子集](X86.md)。全部检查、特化和调度逻辑由 RuneSys 实现。

## 多类型特化

[poly_multi.rn](../examples/poly_multi.rn) 同时使用二元和三元模板。

~~~text
r4 named
poly[ub,ub] TU:U ret(1) endpoly
:u seven=lit[7] yes=eq(seven,seven) call(2,yes,seven)
~~~

T、U、V 分别来自至多三组类型列表，列表由 u、b、x、m 组成，组内不得重复。按笛卡尔积展开，最后一组变化最快。示例的 0 到 3 号签名为 uu:u、ub:b、bu:u、bb:b。用 `fmt` 检查编号。类型替换针对签名，所有实例仍需通过普通类型检查。当前没有按调用点推导、通用 trait 约束或 C++ 偏特化。

## 所有权与跨函数验证

~~~powershell
.\runec.exe prove examples/region.rn --allow-cap=ffi
.\runec.exe build examples/region.rn -o build/region.exe --allow-cap=ffi
.\build\region.exe
~~~

[region.rn](../examples/region.rn) 使用 `r4 named region[checked]`。支持零到八个 u、b、m 形参的函数，入口不接收 m，返回 u 或 b，使用隐式尾值。编译器为底层释放操作声明 ffi 能力，区域检查的操作列表没有开放任意外部调用。此模式属于单独的受检子集。

1. `mnew` 创建唯一所有者。大小是 1 到 16777216 的字面量槽。`msetlen` 显式建立可访问范围。`mget mset mrq mwq` 用常量槽作为字节偏移，检查偏移加宽度的溢出及上界。动态索引无法在本模式证明。
2. `bsh` 可以同时创建多个只读借用，`bmut` 要求独占。用 `unb` 显式结束。`move` 转移所有权后旧槽失效。`mfree` 只能由未借出的当前所有者执行，离开作用域前必须释放。
3. m 形参作为借入值。编译器先总结被调函数每个形参所需的最小长度和读写行为，调用点逐一核对。允许只读别名，任一参数会写入时禁止重叠。调用只能指向之前的函数。禁止把借用作为返回值逃逸。
4. 所有者和借用的结束位置受词法作用域约束。检查 if/else、循环末尾以及可能提前离开循环的 brf。当前策略保守，会拒绝一些需要路径相关推理的合法程序。
5. `check`、`prove` 和 `build` 共用检查。`prove` 至少需要一项义务，报告包含源码 SHA‑256、方法和计数。本例为 16 项。错误举例有 E_REGION_MOVED、E_REGION_ALIAS、E_REGION_SCOPE、E_REGION_BOUNDS、E_REGION_LEAK、E_REGION_BORROW。named 的报错位置指向展开后的文本，可用 fmt 对照正常版本。

验证假设运行时分配成功、内存原语符合其规格。结果只约束受检操作和建模的控制流，不覆盖通用裸指针、借用生命周期参数、线程、FFI、编译器实现及异步调度器。其他循环证明模式参见 [PROOF](PROOF.md)。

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

## 验收边界

| 方向 | 已可实跑 | 尚缺 |
|---|---|---|
| x86‑64 | Windows 应用，独立计算 PE、Linux ELF、BIOS 启动，SSE2 | 共享优化器、跨模块内联、通用 SIMD 和浮点、普通应用跨系统运行、32 位 x86、UEFI 与实机验收 |
| 类型 | 显式三参数特化，区域内移动、借用和跨函数效果 | 通用代数类型、完整 trait、生命周期推导、析构和异常展开语义 |
| 内存与并发 | 静态区域检查，受限动态数组保护，线程接口与协作轮询 | 通用指针与别名模型、原子和数据竞争证明、异步语法降级与运行时 |
| 证明 | 仿射、有限域、区域和 x86‑64 布局四种受限检查 | 一般程序正确性、库契约覆盖、独立证书检查、后端语义保持 |
| 库 | [迁移索引](MIGRATION.md) 与领域模块 | 完整 Rust 与 C++ 标准库的语义、错误和平台差分验证 |

运行 `.\tests\systems.ps1` 检查正反例、执行器、向量和产物结构。模块数、测试用例数和微基准都不能换算成语言兼容率。
