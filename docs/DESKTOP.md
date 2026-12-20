# 从零编译边牧桌宠

在项目根目录运行。需要 Win64 交互桌面。双击 build/collie.exe 也能启动。单击显示爱心，左键拖动，右键松开关闭。窗口透明且置顶，应用不联网，不写入开机启动项。关闭时退出进程。只有有颜色的像素能接收点击。

~~~powershell
New-Item -ItemType Directory -Force build | Out-Null
.\runec.exe check examples/collie.rn --allow-cap=ffi
.\runec.exe build examples/collie.rn -o build/collie.exe --allow-cap=ffi
if ($LASTEXITCODE -eq 0) { .\build\collie.exe }
~~~

[桌宠源码](../examples/collie.rn) 含调色板和逐行像素数据，背景键为洋红。第 0 个函数用两层循环绘制一个色块数组，第 1 个函数根据帧号组合头部、腿、眨眼、尾巴与爱心。最后的入口把绘制函数地址交给 [桌面库](../std/desktop.rn)。绘制发生在同一线程的内存 DC 中，结束后统一放大到窗口，避免以前 worker 画完后又被主线程覆盖。测试会用 GetPixel 验证鼻尖颜色。复用模板改图时也要改对应的像素断言。

## 用命名槽写程序

~~~text
r4 named
:u
start=lit[0] step=lit[1] stop=lit[10] counter=cell(start)
loop
  current=load(counter) more=lt(current,stop) brf(more)
  next=add(current,step) store(counter,next)
end
value=load(counter) sub(value,stop)
~~~

`named` 紧跟 `r4`，参数和函数编号可以直接写十进制整数。名字大小写敏感，按函数重新编号，由 ASCII 字母或下划线开头，可含数字。一个词元内不能有空格。常数仍用 `lit[10]`，操作数里的数字表示槽或函数编号。`name=op(a,b)` 定义结果，`op(a,b)` 也会按指令规则消耗槽位。`loop if else brf end ret` 不占槽，也不能被命名。函数参数依次写 `0`、`1`。例如 `xcall(12,dc,x,y,ink)`、`mcall(0,2,title,size,zoom,key,draw,limit)`。布尔值不能用普通整数替代。每个使用点都要确保该值所在的路径已经执行。

`check`、`fmt`、`build`、`build --opt` 共用编译器内置的 r3 转换逻辑。`fmt` 会给出可单独编译的编号格式，并展开 use。命名错误带原始输入的 source_offset，普通前端的 span 可能是展开后的字节偏移。`visible_slots` 显示当前函数全部槽及类型，`next_slot` 是下一个可分配编号。应用先从命名源码开始，已有紧凑源码仍有效。作为 use 的库应先 fmt 到编号格式。不要直接把 named 与 total 契约拼接，形式验证使用独立的紧凑纯计算文件。

`poly[ub] T:T ret(0) endpoly` 按顺序生成 `u:u` 和 `b:b` 两个具体函数。可选择不重复的 u、b、x、m，替换函数签名中的 T。每个特化体要独立通过类型检查。函数号按展开顺序分配。只支持一个类型形参，不能嵌套。参见 [poly.rn](../examples/poly.rn)。可结合 `own[strict]` 检查部分 move/free 错误，`own[raii]` 检查显式共享与可变借用冲突。[所有权](../examples/r4_struct_own.rn)、[借用](../examples/r4_p4_borrow_raii.rn)和[生命周期](../examples/r4_p6_lifetimes_drop.rn)示例展示不同检查模式。裸指针和 FFI 需要调用者维护生命周期。

## 两个 Win64 模块的入口

| 函数 | 语义 |
|---|---|
| desktop 0 open(titleW,pixels,key,hidden) | 建立方形窗口，位置在主屏幕右下角附近。非零 hidden 隐藏窗口。返回 HWND，0 表示失败 |
| desktop 1 pump(hwnd,scratch) | 消息泵，scratch 为可写的 128 B 地址。0 关闭，1 继续，2 按下左键 |
| desktop 2 show(titleW,size,zoom,key,callback,limit) | 传入 UTF-16LE 零终止标题指针、正方形边长、整数缩放比、COLORREF 颜色键、fnptr 和帧数。limit=0 时持续显示，正数时隐藏运行指定帧数。回调签名 uu:u，参数为内存 DC 与帧值。低 8 位为时间，点击后的 16 帧带第 8 位。回调返回非零会结束并返回错误码 |
| thread 0 spawn(fnptr,arg) | 线程入口 u:u，返回 Win64 句柄，0 失败。确保参数有效期覆盖线程执行 |
| thread 1 join(handle,ms,out) | 等待线程。0 成功，写 8 B，保存低 32 位退出码。258 超时，4294967295 失败。成功前不要读取输出 |
| thread 2 close(handle)，3 current_id()，4 sleep(ms)，5 yield_now() | 释放句柄、取线程 ID、睡眠、让出时间片。等待完成后仍须关闭句柄。详见 [thread.rn](../tests/thread.rn) |

可读版本保存在 [desktop.named.rn](../tools/desktop.named.rn) 和 [thread.named.rn](../tools/thread.named.rn)。修改后执行 `.\runec.exe fmt tools/desktop.named.rn --allow-cap=ffi | Set-Content -Encoding ascii std/desktop.rn`。测试会检查二者内容是否一致。

## 入口点错误

`SetPixel`、`GetPixel`、`StretchBlt` 属于 gdi32.dll，`CreateWindowExW`、`GetDC`、`ReleaseDC` 属于 user32.dll。ext 中每一个名字都可能在启动时被加载，即使没有对应 xcall。不要用占位函数名测试大编号。切分 ext 时核对该文件所有调用编号。

新的前端会在模块合并后扫描常用系统 DLL 的 ext，直接读取 C:\Windows\System32 中 PE 导出名称表。涵盖 kernel32、user32、gdi32、ws2_32、winhttp、iphlpapi、msvcrt、shell32、advapi32、ole32、comdlg32、comctl32。DLL 名忽略 ASCII 大小写，导出名区分大小写。缺失的名称返回 E_FFI_EXPORT。此检查不执行目标 DLL，不检查参数原型、线程或行为。自定义 DLL、未列出的系统库和本机无法读取的映像不受检查。跨平台或不同系统版本仍需目标机验证。

## 验收

`.\tests\agent.ps1` 测试导入错误、命名、泛型、所有权和超过 300 槽的嵌套循环。加 `-Desktop` 会创建自己的测试窗口，校验颜色键、离屏像素、点击、拖动 40 像素、关闭和退出码。普通、优化版本各跑一轮。测试用独立标题，不会向常规版桌宠发消息。
