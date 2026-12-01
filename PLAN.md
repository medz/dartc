# 施工计划

设计见 [ARCHITECTURE.md](ARCHITECTURE.md)。一次只做一步，完成条件全部满足才做下一步。

## 进度

| 步 | 内容 | 状态 |
| --- | --- | --- |
| 1 | LIR：数据、验证、打印、解释 | 完成 |
| 2 | 手写 LIR → macOS ARM64 可执行文件 | 完成 |
| 3 | Dart 源码 → HIR → LIR → 可执行文件，只有整数 | 完成 |
| 4 | 控制流、函数、`int` `double` `bool` | 完成 |
| 5 | 输出：写字节到 stdout | 完成 |
| 6 | 对象、字段、方法、继承、分派表 | 完成 |
| 7 | GC 和栈表 | 完成 |
| 8 | 异常 | 完成 |
| 9 | 闭包、泛型、类型检查 | 完成 |
| 10 | 官方 `dart:core`：字符串、集合、`print` | 完成 |
| 11 | 记录、模式、枚举、扩展、生成器、async | 完成 |
| 12 | FFI、导出函数、库和目标文件、`dart:io` | 完成 |
| 13 | Linux，x64 | 完成 |
| 14 | 优化 | 完成 |
| 15 | 换掉旧编译器 | 完成 |

## 每一步的完成条件

**1 LIR。** 每种指令都能打印、验证、解释；每条验证规则都有一个被拒绝的例子；`dart analyze` 无问题。

**2 第一个可执行文件。** 测试里手写 LIR 函数，产物能在本机运行，退出码和 LIR 解释器一致。覆盖所有 `i64` 指令、分支、循环、调用、寄存器不够用的情况。

**3 最小的 Dart。** 这样的程序能编译运行，结果和官方 `dart` 一致：

```dart
import 'dart:io';
void main() { exit(1 + 2 * 3); }
```

不支持的语法报出文件、行、列。

**4 控制流和数字。** 只翻译 `main` 能到达的函数；`world` 推迟到第 6 步，有虚调用时才需要。`if`、循环、`switch`、递归、整数和浮点运算。整数除零等检查留到第 8 步，之前遇到就报"不支持"。对照 `dart` 运行随机生成的表达式。

**5 输出。** `print(常量字符串)` 写到 stdout，从这一步起比较 stdout。

**6 对象。** 加入 `world`。类、构造、字段、方法、`super`、接口、抽象类。内存先只分配不回收。

**7 GC。** 加入需要静态根的东西：顶层变量、静态字段、`const` 对象。内存上限下反复分配能跑完；每次分配都强制回收的模式下，前面所有测试都通过。

**8 异常。** 补上会抛异常的运算：`x!`、除数、移位位数不是常量的情况，`toInt()` 和 double 的 `~/`。`throw`、`try`、`catch`、`finally`、重新抛出、未捕获退出码。栈溢出、内存不够、`final` 变量在自己的初始化中又被赋值，都变成异常。

**9 闭包、泛型、类型检查。** 分四小步，每小步单独完成和提交：

- 9a：装箱（数字当作 `Object`、可空数字、`num`、用数字覆盖 `Object`）、`is`、`as`、`dynamic` 的值、`covariant` 参数的检查。
- 9b：闭包、函数类型、方法提取。
- 9c：泛型类和泛型函数，运行时类型，泛型的协变检查。
- 9d：`dynamic` 调用。`noSuchMethod` 需要 `Symbol` 和 `List`，移到第 10 步。

**10 标准库。** 官方源码用到的语言功能先补上。分小步，每小步单独完成和提交：

- 10a（完成）：官方源码要用的语言功能：mixin、级联、`?.` 链、`late`、重定向工厂。
- 10b（完成）：读 `src/sdk/std` 的官方源码，加补丁后一起分析和编译；数组、字符串、`print`；错误用官方的类。
- 10c（完成）：列表、集合、映射、`for-in`、字面量。`hello`、`print_integers`、`map_sum`、`persistent_cell` 四个程序通过。
- 10d（完成）：其余的 `dart:core`、`dart:math`、`dart:convert`、`dart:collection`、`dart:typed_data`，`noSuchMethod`，正则表达式，`Type` 的值，泛型函数当作值，简单的模式。第 8、9 步的限制都取消了，只有堆栈的文字还是空的。

第 10、11 步留下的限制：

没有做的内容都在 [GitHub issues](https://github.com/medz/dartc/issues)，那里有例子和完成条件。下表只是概要。

| 限制 | 何时解决 |
| --- | --- |
| 堆栈里标准库的帧，名字和行号是 dartc 自己的标准库的，不是官方补丁的 | 不改 |
| SIMD 类型（`Float32x4` 等）用普通的 Dart 算，不用机器的向量指令 | [#135](https://github.com/medz/dartc/issues/135) |
| 函数类型的文字里，命名参数按字母排序；官方按声明的顺序 | [#130](https://github.com/medz/dartc/issues/130) |
| macOS 上 TLS 的客户端和服务端都只到 TLS 1.2，服务端不协商 ALPN（Secure Transport 没有这两个功能）；带密码的私钥、macOS 上不是 RSA 的私钥、`keyLog`、`setClientAuthorities`、`TRUSTED CERTIFICATE` 格式的证书、`allowLegacyUnsafeRenegotiation` 还不支持，用到时报错 | [#136](https://github.com/medz/dartc/issues/136) |
| 没有 `materialize` 的 `TransferableTypedData`，以及发给已关闭端口的，它们的字节不释放 | [#137](https://github.com/medz/dartc/issues/137) |
| `kill(priority: Isolate.immediate)` 也要等 isolate 回到事件循环，不打断正在运行的代码 | [#134](https://github.com/medz/dartc/issues/134) |
| 第一个 isolate 的错误：`setErrorsFatal(false)` 只对事件循环里的错误有用，`main` 同步抛出的错误照样结束程序 | [#131](https://github.com/medz/dartc/issues/131) |
| isolate 结束后，它的收件箱（一百多字节）不释放，因为别处的 `SendPort` 可能还指着它 | [#138](https://github.com/medz/dartc/issues/138) |
| 第一个以外的 isolate 不能做给 C 调用的函数（`Pointer.fromFunction`、`NativeCallable`） | [#139](https://github.com/medz/dartc/issues/139) |
| `NativeCallable.isolateGroupBound` 和官方稳定版一样，算完参数后报 `Encountered shared data api when functionality is disabled. Pass --experimental-shared-data` 并 abort；错误前面不带官方 VM 源文件的位置，也没有官方的崩溃堆栈（地址每次都不同） | 官方能用时再做（[#127](https://github.com/medz/dartc/issues/127)） |
| C 发来的不可修改的外部 typed data（`kUnmodifiableExternalTypedData`）在 Dart 里改不了；官方 3.14 建了不可修改的视图却把底下的数据交出去，还标成深度不可变，所以能改 | 不改，官方的错（`message_snapshot.cc` 的 `TypedDataViewMessageDeserializationCluster`） |
| 原生端口的处理函数拿到的外部 typed data 都是 `kTypedData`；官方把不可修改的给成 `kUnmodifiableExternalTypedData`，但只填了 `as_typed_data`，处理函数把它再发出去时会读到没初始化的 `peer` 和 `callback` | 不改，官方的错 |
| C 发给原生端口的 `kNativePointer` 原样交给处理函数；官方在这里 `UNREACHABLE()` 结束进程 | 不改，官方的错 |
| 终结器（`NativeFinalizer`、`Dart_NewFinalizableHandle` 等）的 C 函数在 isolate 里运行，调用 Dart API 也能用；官方在 isolate 外运行，除 `Dart_DeletePersistentHandle`、`Dart_DeleteWeakPersistentHandle` 外调用 API 会报 `expects there to be a current isolate` / `expects to find a current scope` 或崩溃。抛给终结器调用的错误（如 `Dart_PropagateError`）结束程序，不抛进 Dart | 不改，官方文档（`NativeFinalizer` 的说明）说其他 API 是未定义行为 |
| 不能发送的对象，错误的文字里没有官方的库名、私有名字的后缀和引用的路径；`(object is a …)` 那几种和官方相同 | 不改 |
| 闭包只捕获用到的变量，所以官方因为闭包带着整个上下文而拒绝发送的，dartc 可能发得出去 | 不改，官方的文档说这是 VM 的实现选择 |
| `Isolate.packageConfig`、`resolvePackageUri`、`spawnUri` 抛 `UnsupportedError` | [#132](https://github.com/medz/dartc/issues/132) |
| 有条目的 `Expando` 还不能发送，抛 `UnsupportedError`：它的表按键的地址排，复制后的键地址不同，而 `dart:core` 的重排在 `dart:isolate` 里用不到 | [#133](https://github.com/medz/dartc/issues/133) |
| `Platform.version` 写的是 dartc，不是官方的编译日期 | 不改 |
| analyzer 和官方的差别，见 [specs](specs/README.md) | 已按官方处理 |

**11 其余的语法。** 分小步，每小步单独完成和提交：

- 11a（完成）：扩展、扩展类型、枚举。
- 11b（完成）：记录；记录、列表、映射、对象的模式；模式的赋值和声明。
- 11c（完成）：主构造函数、点简写等其余的同步语法。
- 11d（完成）：生成器 `sync*`。
- 11e（完成）：`async`、`await`、`async*`、`await for`，`dart:async`，事件循环。

**12 和 C 往来。** 分小步，每小步单独完成和提交：

- 12a（完成）：`main` 的参数。
- 12b（完成）：`dart:ffi`：指针、内存、调用 C 函数、动态库、`@Native`。
- 12c（完成）：结构体、联合、数组。
- 12d（完成）：回调：C 调用 Dart，回收器和异常越过 C 的栈帧。
- 12e（完成）：`@Export`，目标文件、静态库、动态库，C 头文件。
- 12f（完成）：编译官方 `dart:io` 源码，补上文件、目录、标准输入输出、环境。

网络、子进程、`dart:isolate` 不在这一步。

**13 Linux，x64。** 目标是 `linux-arm64` 和 `linux-x64`。`macos-x64` 不做：macOS 27 不支持 Intel，没法验证。分小步：

- 13a（完成）：`Target`；ELF 可执行文件；系统函数按系统分开（`lower/system_calls.dart`）；Linux ARM64 的程序。
- 13b（完成）：Linux 的 FFI 传值、`dart:io`、目标文件、静态库、动态库。
- 13c（完成）：发码的公共部分（`emit/function.dart`）和机器有关的部分（`Machine`、`Backend`）分开；x64 的汇编和发码。
- 13d（完成）：Linux x64 的完整程序，包括 FFI、`dart:io` 和库。

Linux 的程序要 glibc 2.34 以上。测试在 Docker 容器里运行，见 `test/support/hosts.dart`。

**14 优化。** 每个优化能单独关闭；关和开结果相同；没有可量的收益就不留。

`tool/bench/programs` 有 12 个程序，`dart run tool/measure.dart` 和官方 AOT 比较。开始时的时间是官方的 1.3 到 115 倍，现在是 1.0 到 3.5 倍。加 `-devirtualize` 或 `-inline` 就不做那种优化：少了任一种，五个程序慢 1.4 到 3.6 倍。

- 14a（完成）：基准程序和量的工具。
- 14b（完成）：小整数放在引用里，不分配内存。
- 14c（完成）：新领域 `optimize`，HIR → HIR：常量、去掉虚调用、内联、去重复、去掉没人用的对象。
- 14d（完成）：只看分派表、静态类型和刚比较过的类，不做全程序的类型推导。`this` 的调用少检查参数。
- 14e（完成）：发码：立即数、比较和跳转合并、引用留在寄存器里、抛出的代码放最后。
- 14f（完成）：没用过的格子直接取，不先串成链表；分配的快路径更短。
- 14g（完成）：`dynamic` 调用找不到成员时，所有类共用一个函数，以前每个类一个。dartc 编译自己从 57 MB 变成 36 MB，从 60 秒变成 45 秒；`hello` 从 463 KB 变成 397 KB。
- 14h（完成）：512 字节到 32 KB 的对象共用块，不再各自 `mmap`；用掉回收来的格子也算分配，所以堆不再一直长大。dartc 编译出的 dartc：

  | | 之前 | 之后 | 官方 AOT 编译出的 dartc |
  | --- | --- | --- | --- |
  | 编译 `hello` | 4.1 秒，1253 MB | 4.4 秒，446 MB | 1.2 秒，253 MB |
  | 编译自己 | 529 秒，17.5 GB | 342 秒，5.9 GB | 64 秒，3.0 GB |

  编译 `hello` 时回收更勤，所以慢一点。编译自己时剩下的时间约七成在回收，多数是标记。
- 14i（完成）：编译时间里的平方级步骤：LIR 的验证、`packRows`、可能的接收者、HIR 常量的验证。dartc 编译自己的 `lower` 从 7.8 秒变成 3.1 秒，`emit` 从 14.0 秒变成 6.0 秒，`translate` 从 8.3 秒变成 6.3 秒，产物逐字节相同。
- 14j（完成）：判断类的表，八种判断共用一个字节。dartc 从 42.5 MB 变成 35.4 MB；`hello` 不变。
- 14k（完成）：只解析程序到得了的标准库。没有导入 `dart:io` 的程序，加载从约 1.1 秒变成 0.9 秒，内存从 229 MB 变成 181 MB，产物逐字节相同。
- 14l（完成）：更短的代码：函数开头的栈检查、虚调用、成对存取寄存器；函数被调用时的名字由运行时问；栈表每项 4 字节。dartc 从 31 MB 变成 25 MB，`hello` 从 397 KB 变成 364 KB。
- 14m（完成）：类、枚举和 mixin 里读 `this` 的成员时，不再检查结果的类型。`sorting` 从官方的 3.31 倍变成 1.63 倍（1111 ms → 549 ms），因为 `where` 每取一个元素都要检查一次 `_f`。

- 14n（完成）：`--symbols` 时，可执行文件和动态库带每个函数的名字，`sample`、Instruments、`perf` 能直接显示函数名。默认不带，因为 `hello` 在 macOS 上会多 34 KB（446 KB → 480 KB），在 Linux ARM64 上多 40 KB。

- 14o（完成）：`dart run tool/size.dart <程序> [函数]` 列出文件各部分、最大的函数、各个库和类的字节；给了函数时，列出从 `main`（或运行时的入口、`ProgramTranslator` 的某一步）到它的那串函数。这串函数在翻译时记下，不要时不记，产物逐字节相同。`hello`（446,247 字节）：代码 61.5%，加载器的头、对齐和表 11.3%，源码位置 11.1%，栈表 6.8%，常量对象 6.8%；最大的函数是 `NoSuchMethodError.toString`（14 KB），因为 `print` 的字符串插值可能遇到任何对象的 `toString`。

- 14p（完成）：`tool/bench/baseline.json` 记每个基准程序的运行时间（官方 AOT 的倍数）、字节、编译时间和最多用的内存；`dart run tool/measure.dart` 显示和它比的变化，`--update` 写它。编译用官方编译器构建的 dartc，它自己报时间和内存。`dartc` 是 dartc 构建的 dartc 编译 `hello`，`--self` 时加上 `dartc-self`，编译自己；倍数是和官方构建的 dartc 比。2026-11-28：基准程序 0.90 到 2.98 倍，编译约 1.1 秒、210 MB；dartc 29 MB，编译它 31 秒、2.3 GB；编译 `hello` 慢 3.5 倍，编译自己慢 4.8 倍。文件按页对齐，所以字节的变化不到一页时看不出来。

- 14q（完成）：类型参数是 `int`、`String`、`double`、`bool` 时，调用处按对象的类判断，不再进 `isInstance`：降低时类型已知就用类的测试，否则查一张按类编号的表（`.sealed`），对不上才调用运行时。每处约多 72 字节。2026-11-28：flips 2.36→2.11 倍，sieve 1.35→1.06 倍，其他多数快 2% 到 5%，shapes、calls 略慢；字节多 2% 到 8%（flips 462,759→479,271），dartc 多 4.9%。
- 14r（完成）：优化时，对象不是 null、类已知、类型是密封的，`isInstance` 的调用直接得出真假（`decideTypes`）。拆箱再装箱折叠成原来的对象时换成 `HirRefine`，不生成代码，下一遍还知道它是盒子；拆箱只记在作用域里，问类型时才查，编译不变慢。2026-11-28：flips 2.11→1.24 倍，sieve 1.06→0.88 倍，其他在噪声内；代码只少不多（flips 303,664→302,704），dartc 30,714,009→30,697,497 字节；编译 dartc 31.9 秒，和之前一样。
- 14s（完成）：分配在调用处只调用一次：`heap` 的 `allocate` 直接叫 `.allocate`，没有内存时由它调用钩子 `outOfMemory` 抛 `OutOfMemoryError`，去掉了检查 0 的包装函数和它的栈帧。没有把快路径复制到调用处（texts 约 2,300 处，每处约 60 字节），也没有省掉存 0（构造函数被内联得更多，dartc 多 82 KB）。2026-11-28：代码少 40 字节（trees 298,200→298,160，texts 595,276→595,236，sorting 383,032→382,992），文件字节不变；trees、texts、sorting 的速度在噪声内（三次测量各在 ±7% 内来回）。

没有做：循环不变量外提；对象的逃逸分析。

**15 换掉旧编译器。** 分小步：

- 15a（完成）：删旧测试之前，把其中能直接运行的程序都和官方 `dart` 对照一遍，修好找出的错误，加进新测试。
- 15b（完成）：命令行和 `lib/compiler.dart` 用新的 `driver`；`-D`、`--enable-asserts`。
- 15c（完成）：`tool/build.dart` 把标准库装进编译器，产物是一个文件，不用装 Dart SDK。
- 15d（完成）：删掉旧领域、旧测试、旧工具、`sdk/runtime`、`sdk/patches`。

对照旧程序时留下的差别，都不改：

| 差别 | 原因 |
| --- | --- |
| 父类的方法在子类里被抽象地重新声明成 `covariant` 时，提取出的函数的类型、参数的默认值 | 官方前端生成的转发方法的细节 |
| 提取的构造函数的文字（`Token\|constructor#…`） | 官方内部的名字 |
| `typedef` 有自己的类型参数时，经过它提取的构造函数和直接提取的相等 | 官方认为不等 |
| 相等的 `Type` 都是 `identical` | 官方有时不是 |
| 泛型类的 `late final` 字段，赋值时检查类型 | 官方没有检查 |
| 没有实现的 `external` 成员，mixin 的在错误里写 mixin 的名字；官方写混入后的类 | 官方内部的名字 |
| `const bool.fromEnvironment('dart.vm.product')` 是 true | 和官方 AOT 相同，和 `dart run` 不同 |

**16 自举。** dartc 能编译自己，不用改源码。

- 16a（完成）：驱动不用子进程、`dart:isolate` 和 `zlib`；`dart:developer` 的 `Timeline` 和 `log`。
- 16b（完成）：`tool/build.dart --with=<dartc>` 用 dartc 构建。第二代和第三代逐字节相同。测试 `test/driver/build_test.dart` 只在 `DARTC_SELF_HOSTING=1` 时编译自己，因为要很多分钟和约 6 GB 内存。

| | 官方 AOT 编译出的 dartc | dartc 编译出的 dartc |
| --- | --- | --- |
| 尺寸 | 22 MB | 31 MB |
| 编译 `hello` | 1.0 秒，208 MB | 3.6 秒，364 MB |
| 编译自己 | 30 秒，2.3 GB | 165 秒，5.4 GB |

**17 分发。** 0.6.0 的 pub 包随附 dartc 生成的三种宿主共享库。CLI 和 Dart API 通过同一份本机库编译，`tool/release.dart` 同时生成公开包目录和归档。

在 macOS ARM64、Dart 3.14.0 上，通过本机 pub 镜像对比迁移前的源码包（`496c89be`）和预编译包。`dart run dartc@<版本> --help` 三次清空包缓存和运行器缓存，启动中位数从 15.23 秒变为 2.75 秒。九次命中缓存时从 54 毫秒变为 46 毫秒。包括依赖在内，镜像传输量从 5.89 MB 增至 32.86 MB，公网耗时取决于带宽。`tool/measure.dart sieve` 的产物大小均为 479,271 字节，运行时间相对官方 AOT 的区间重叠。
