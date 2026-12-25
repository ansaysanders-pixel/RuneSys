# RuneSys 第 8 期 · 全语言类型化 MIR、关联类型传播、可变单元来源、异步超时与常量折叠

## 1. 从源码复测

在仓库根目录执行。全部编译器、MIR 构建、借用/来源分析、Trait 求解器、异步调度降级、x86-64 优化器与证明检查均在 [compiler/runec.RuneSys](../compiler/runec.RuneSys) 中由 RuneSys 自身实现，零 `rustc`、Cargo 或 Python 依赖。

~~~powershell
.\bootstrap\verify.ps1 -BuildOnly
.\runec.exe mir compiler/runec.RuneSys --allow-cap=cli,fs.r,fs.w,io > bootstrap/out/self_mir.json
.\runec.exe build examples/p8_projection.rn --opt --allow-cap=ffi -o bootstrap/out/p8_proj.exe
.\runec.exe build examples/p8_timeout.rn --opt --allow-cap=ffi -o bootstrap/out/p8_timeout.exe
.\runec.exe build examples/p8_cell_origin.rn --opt -o bootstrap/out/p8_cell.exe
.\runec.exe build examples/p8_div_opt.rn --opt -o bootstrap/out/p8_div_opt.exe
.\runec.exe prove --equiv-affine examples/p8_affine_const.rn
.\tests\phase8.ps1
~~~

上述 4 个可执行示例运行退出码均为 `42`，`prove --equiv-affine examples/p8_affine_const.rn` 返回 `PROVED`。

## 2. 全语言统一类型化 MIR 与有序操作数

* **全方言构图与自举扩容**：`fn 997` 将类型化 MIR 入口从仅限 `r4` 扩展至 `r1`、`r2`、`r3`、`r4`。主 Arena 在 `fn 1822` 从 64 MiB 扩容至 96 MiB；解码索引从 `42,000,000` 迁移至 `67,108,864`（`fn 262/509/990/992/1349/1378`），源码长度上限从 1 MiB 提升至 4 MiB（`fn 997/999`）；MIR JSON 缓冲区提升至 64 MiB（`fn 984/998`）。
* **自举 MIR 修复两处跨作用域读取**：首次导出编译器自身 `compiler/runec.RuneSys`（1,273,999 B）的 MIR 时，检出 `fn 617`（x86 循环重放读取内层 `else` 槽 88）与 `fn 1001`（错误退出路径读取 `if` 内槽 50）两处潜在未定义槽读取并已修复。当前 `runec.exe mir compiler/runec.RuneSys --allow-cap=cli,fs.r,fs.w,io` 退出码 `0`，输出 `30,862,463` 字节完整类型化 MIR JSON。
* **保留原始顺序的 `args` / `arg_types`**：在 `mirbuf` 空闲区 `1,450,000..1,752,768` 记录每节点最多 8 个有序实参槽号与计数（`fn 973/990`），在 `fn 982` 导出 `"args":[...]` 与 `"arg_types":[...]`，保留重复操作数与原始位置顺序（例如 `add00` 导出 `uses:[0]`、`args:[0,0]`、`arg_types:["u","u"]`），同时兼容原有 `uses`/`use_types`。

## 3. 经可变单元传递的指针来源追踪

* `fn 994` 的 1,024 位指针来源位图分析扩展覆盖 `cell`（248）、`load`（249）与 `store`（250）：
  * `c = cell(p)` 将初始值 `p` 的来源位图传播到单元槽 `c`；
  * `store(c, p)` 将 `p` 的来源位图并入 `c` 的累计位图（含循环携带回边）；
  * `q = load(c)` 继承单元 `c` 的来源位图。
* 任一写入该单元的缓冲区在 `mfree` 后经 `load(c)` 解引用时，在优化前后均拒绝并报 `E_MIR_INVALIDATED`；释放无关缓冲区后经 `cell/store/load` 读写（[examples/p8_cell_origin.rn](../examples/p8_cell_origin.rn)）正常通过并运行返回 `42`。

## 4. 关联类型链式传播（`blanket_item[Dst:Req:@Src]`）

* `fn 1591`（具名 Trait 重写）、`fn 1527`（规则解析，将 `@Src` 编码为 `128 + src_trait_id`）与 `fn 1522`（内层不动点传播）协同支持 `blanket_item[Dst:Req:@Src]`。
* 支持多跳链式投影（如 [examples/p8_projection.rn](../examples/p8_projection.rn) 中 `Source -> Map -> Sink` 配合 `blanket[Sink:Map:0?Map=@Source]` 与 `require[0:Sink=u+Map=@Sink]`）。
* 冲突的具体关联项与传播结果报 `E_TRAIT_ITEM`；缺失源关联项或无具体基底的环状投影无法满足约束并报 `E_TRAIT_BOUND`。

## 5. 异步超时调度（`timeout_on`）

* `fn 1584` 与 `fn 1585` 新增 `timeout_on(task, budget, fallback)` 降级原语（[examples/p8_timeout.rn](../examples/p8_timeout.rn)）：
  * 在单线程逻辑时钟上轮询 `task`，若在 `clock <= budget` 内就绪则从帧尾读取完整 64 位结果并释放任务帧；
  * 若超出 `budget`、任务永久阻塞或时钟溢出，则安全释放任务帧（无泄漏）并返回 `fallback`。

## 6. x86-64 `--opt` 优化与形式证明扩展

* **`div`/`rem` 常量折叠**：`fn 179` 新增操作码 9（`div`）与 10（`rem`），遵循 RuneSys 除零返回 0 语义；`fn 290` 在 `--opt` 直线代码中自动折叠常量 `div`/`rem` 为单条 `mov rax, imm64`。在 [examples/p8_div_opt.rn](../examples/p8_div_opt.rn) 中，未优化产物含 `48 F7 F1`（`div rcx`），`--opt` 产物已全部折叠消除且两者运行均返回 `42`。
* **`prove --equiv-affine` 常量运算扩展**：`fn 1818` 扩展支持两侧均为常量的 `shr`、`div`、`rem`、`and`、`xor`、`or` 子表达式（[examples/p8_affine_const.rn](../examples/p8_affine_const.rn) 返回 `PROVED`），保持 `n+1` 组基向量覆盖全部 $2^{64n}$ 组输入的数学完备性；不满足等价报 `E_EQUIV_COUNTEREXAMPLE`，含非常量 `div`/`rem`/`shr`/位运算仍报 `E_EQUIV_UNSUPPORTED`。

## 7. 自举固定点与复测记录

编译器源码 `compiler/runec.RuneSys`（1,824 行 / 1,823 函数，1,273,999 字节）SHA-256 为 `C646FC6ACB0FC4FED7573FF65A960E6500256A5C6790D558BF0A85B9A8B15610`。从 Stage-0 `hex0.hex0` 经 Stage-1 `hex1.hex0`、Stage-2 `runec0.hex1` 到 Stage-3 自举编译全部零外部工具链达到字节固定点：

| 构建 | 字节数 | SHA-256 |
|---|---:|---|
| Stage-0 `hex0.exe` 固定点 | 2,048 | `0E752EB4BB48C658BAB308DB088EFDED151DE5989334BE23591892E17C49711C` |
| 默认自举 `runec.exe`（`stage2 == stage3`） | 3,538,432 | `1BC2D7CBC71A8BF8F4F16C40A288800F0F6BAA080DE1FB5EC06E389B0C11C092` |
| 两轮 `--opt` 自编译固定点（`opt2 == opt3`） | 3,085,312 | `36762E50E483CC7F18D9C582D0885305A5DAD2E045B7B1AA3525722F305910FB` |

* `prove --verify-compiler` 在 119 项有限内核测试上返回 `TESTED`（`cert_sha256: 3709015984821b7cd7e00697509af5221c599a2589499a67e3c826d864dc5280`）。
* 适用边界：Trait 求解器仍为有限规模（64 Trait / 64 接收类型 / 单项标签）规则求解，未涵盖任意嵌套投影、高阶量化（HRTB）与全局 crate coherence；指针来源追踪覆盖栈/堆单元 `cell/store/load` 与算术/选择传播，不覆盖经任意堆内存间接读写、跨函数逃逸与外部回调；异步调度为单线程逻辑时钟执行器，不提供系统定时器、通用 Waker/Pin 与多线程工作窃取；`prove --equiv-affine` 为源码级仿射等价证明（`scope=source-only`），不构成全语言机器码语义等价证明。
