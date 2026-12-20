# RuneSys 应用编程入口

第一次接触仓库时，先读本页。编写应用通常只需要这里和目标模块的 [函数编号及示例](docs/MIGRATION.md)。网络、图形和原有模块见 [API 速查](docs/STDLIB.md)。GEMINI.md 的旧任务书、GBNF 和旧论文主要描述早期设计，不能当作 r4 的完整语法。除非在改编译器，跳过自举源码。

## 选择 x86‑64 路径

桌面、网络、线程和普通应用用下文的 r4 named。独立 CPU 计算用 [标量](examples/x64_update.rn)、[SSE2](examples/x64_simd.rn) 和 [数组](examples/x64_array.rn)。不依赖 Windows 的入口用 [kernel.rn](examples/kernel.rn)。先看 [格式约束](docs/X86.md)，不要在 bare 子集中混用 DLL 或 use。泛型、受检借用、协作轮询见 [系统编程](docs/SYSTEMS.md)。用 .\tests\systems.ps1 核对既有行为。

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
