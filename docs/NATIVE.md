# Win64 修复记录与复测方法

## 原示例为何不能作为联网证据

原测试给 WSAStartup 的可写地址只来自 16 字节缓冲，后面把同一缓冲传作 MessageBoxA 的文字。新实现为 [WSAStartup](https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-wsastartup) 单独分配 512 字节。socket 返回非 INVALID_SOCKET 只验证创建。原例没有调用 connect、send 或 recv，无法据此判断远端状态。也没有足够依据把原先所有 connect 失败归为同一个原因。

动态导入在同一文件中跨 ext 块连续计数。原版已支持多位 mset 操作数和多个整数参数。按照 [Microsoft x64 ABI](https://learn.microsoft.com/en-us/cpp/build/x64-calling-convention)，前四个整数或指针参数走寄存器，后续参数走栈。[CreateWindowExW](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-createwindowexw) 有 12 个参数。本次保留并修复工作区已有的扩容与链接改动。测试上限 32 验证的是编译接受与超限拒绝；实际绘图使用 12 参数建窗和 9 参数 BitBlt。

## 编译器改动定位

compiler/runec.RuneSys 使用 r3，历史函数集中在第一行，原生循环验证与入口单独分行，以下为 0 起算的函数号，便于用开发工具定位。

| 位置 | 改动与复现 |
|---|---|
| 244 | 每个 bytes 常量后补齐到偶数字节边界，保持切片长度。两个相邻 UTF-16LE 字符串不再使窗口接口收到奇地址。旧代码曾返回 998 |
| 443、444 | r4 描述符分配基址从 2064 移到 8208，为 1024 个 8 字节槽留空间。保持较早协议的基址。测试覆盖建缓冲后跨过槽 256 再读取、栈与队列多次操作 |
| 425 | 每个 loop 结构记录末尾未修补 brf 的偏移，使用 rel32 占位符串起上一处偏移。end 发射回跳后逐个回填。旧版仅回填最后一项，关窗后仍可能继续循环。见 tests/multi_break.rn |
| 181、337–342、373–375、441 | 修补缺失的调用操作数，保留模块表和 xcall 家族重定位，令 pub 校验读取新的源偏移表及长度表。测试覆盖嵌套 use、根文件 ext、不同模块的 DLL、越权、循环依赖和本地 call |
| 127、303、305、369、370、405 | 保留工作区扩大后的 Win64 出参区。FFI 签名和指针生命周期仍需人工核对，不提供动态原型校验 |

开始工作时未提交的自举源码无法通过 check，部分调用只剩函数号。未完成的证明器尾段按原文保存在 compiler/experimental/proof-draft.txt，包含原草稿的入口。原 1,194 函数版本第 779–787 号函数检查导出，1037–1077 为仿射验证与分派，1078–1097 包含有限域验证、命名语法和泛型特化，1098–1129 为共享解析与 RV 后端，1130–1157 为 x86‑64 后端，1158–1190 为区域验证，1191–1192 处理分派，1193 是入口。原始 v2 发布哈希请查 README。当前版本见 [OPT5.md](OPT5.md)。函数编号按 0 起算，561–570 和 604–607 涉及循环优化，1065–1077 涉及内联与函数删除，1383–1386 涉及 NLL，1433–1435 输出 HIR，1436–1442 处理模板，1443–1451 处理本地包，1452 是入口。

## 可复现的测试

~~~powershell
.\bootstrap\verify.ps1 -BuildOnly
.\tests\native.ps1
.\tests\native.ps1 -Desktop -Loopback
.\tests\library.ps1
.\tests\proof.ps1
.\runec.exe prove examples/proof_add.rn
~~~

BuildOnly 在独立目录从 hex0 构建并验证两个不动点，成功后才复制到根目录。当前验证使用 tests/proof.ps1 和 tests/library.ps1 驱动原生编译器和测试程序，不需要 Python。tests/native.ps1 检查模块、原生断言、链接负例和 FFI，Desktop 需要 Windows 桌面，Loopback 只访问本机。下方联网和桌面结果来自前一次修复时的运行。本次复验了 BuildOnly、证明、标准库、GDI 和回环网络，未跑完整 18 阶段集成。若沙箱不允许创建 ICMP 句柄，回环测试的 ping 可能返回 3。

~~~powershell
New-Item -ItemType Directory -Force build | Out-Null
.\runec.exe build examples/gui_net.rn -o build/gui_net.exe --allow-cap=ffi
.\runec.exe fmt examples/gui_net.rn --allow-cap=ffi | Set-Content -Encoding ascii build/gui_net.rn
.\runec.exe build build/gui_net.rn -o build/standalone.exe --allow-cap=ffi
Get-FileHash build/gui_net.exe,build/standalone.exe
~~~

本机两种产物均为 14,336 字节。实际运行时，窗口标题显示 www.baidu.com 与 HTTPS 200，两秒后仍响应，发送正常关闭消息后进程以 0 退出。像素颜色校验在离屏位图上进行。音调示例仅验证编译。

## 独立的公网探针

下列命令会访问相应站点。程序以进程退出码报告，使用 PowerShell 的 $LASTEXITCODE 查看。以下为一次网络环境的观测，不设为离线测试门槛。

~~~powershell
foreach ($name in 'https_status','https_163','ping','ping_163') {
    .\runec.exe build "examples/$name.rn" -o "build/$name.exe" --allow-cap=ffi,io
    if ($LASTEXITCODE) { throw "build failed for $name" }
    & ".\build\$name.exe"
    "$name -> $LASTEXITCODE"
}
~~~

| 目标 | HTTPS 状态 | IPv4 ICMP |
|---|---|---|
| www.baidu.com | 200 | 返回 4，未得到成功回复，无法据此区分超时与发送调用失败 |
| www.163.com | 200 | 返回 0，成功 |
| 127.0.0.1 | 本地明文 HTTP 测试验证请求和完整响应 | 返回 0，成功 |

早期独立 Winsock 探针对百度 80 端口访问曾在 recv 阶段失败，未据此报告明文公网成功。WinHTTP 的 HTTPS 200 表示获得 HTTP 响应头，未校验网页正文。命令行的 ping 示例每次只请求第一个 IPv4 地址。
