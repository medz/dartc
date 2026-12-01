# Dart 语言规范

这里只列规范在哪里、dartc 的目标是什么。现在支持到哪里，见 [README](../README.md#know-what-to-expect) 和 [PLAN](../PLAN.md)。

## 基线

语言和标准库是 Dart SDK 3.14.0，标准库固定在 [fa8c1270](https://github.com/dart-lang/sdk/tree/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib)。3.14 没有新增语法，变化见 [3.14 语言变化](https://dart.dev/resources/language/evolution#dart-3-14)。

语言规范是标准，官方 `dart` 是最主要的参照，见 [ARCHITECTURE](../ARCHITECTURE.md)。两者不同时逐条判断：官方遗漏了规范的意思，或官方错了，就按规范做；规范落后于后来的特性，定义缺失或没有更新，就按规范的本意和后来的特性补上。判断写在下面“按语言规范而不按官方的地方”，测试程序有 `// official: …` 一行。

## 目标范围

目标是完整的 Dart 语言和原生程序需要的标准库。以下明确不做：

- 全部 JavaScript 互操作：`dart:js`、`dart:js_util`、`package:js`、`dart:js_interop`、`dart:js_interop_unsafe`。
- 动态反射：`dart:mirrors`。`Type`、`runtimeType`、泛型类型信息、`dynamic` 调用、`noSuchMethod` 不在此列，都要支持。

Wasm 是以后的目标。

## analyzer 和官方编译器的差别

静态检查和常量求值用 analyzer 14.7，它和官方编译器有时不同。下面几条已在 3.14.0 上试过，由 `patches/analyzer@14.7.0.patch` 在解析时处理：

- `extension type E<T>(T value) { T get() => value; }` 时，`B extends E<int>` 的值可以调用 `get()`。
- 结构体里可以不写 `this` 就用自己的字段的 `.address`。
- 延迟导入的 `prefix.Type<int>`，当作值，是错误。
- 明确写出泛型扩展的运算符 `E<int>(box) + 7`：参数和结果的类型按给出的类型参数算。省略类型实参时，按接收者推断。

## 规范

主规范固定为 [dart-lang/language@6a254a68](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex)。它还没有写进 Dart 3 的全部特性，新特性看同一版本的 [accepted](https://github.com/dart-lang/language/tree/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted)。没有接受的提案不是目标。[网上的草案](https://dart.dev/to/spec-draft)便于查章节，但内容会变。

| 主题 | 主规范 | 特性规范 |
| --- | --- | --- |
| 词法、作用域、错误 | §6、§7、§21 | [语言版本选择](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.8/language-versioning/feature-specification.md)、[数字分隔符](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.6/digit-separators/feature-specification.md) |
| 变量 | §8 | [空安全与 late](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md)、[通配变量](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.7/wildcard-variables/feature-specification.md) |
| 函数 | §9、§17 | [构造器提取](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.15/constructor-tearoffs/feature-specification.md)、[私有命名形参](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.12/private-named-parameters/feature-specification.md) |
| 类、mixin、枚举 | §10–§16 | [类修饰符](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/class-modifiers/feature-specification.md)、[主构造器](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.13/primary-constructors/feature-specification.md)、[增强枚举](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.17/enhanced-enums/feature-specification.md) |
| 扩展类型 |  | [extension types](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.3/extension-types/feature-specification.md) |
| 表达式 | §17 | [空安全](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md)、[空感知元素](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.8/null-aware-elements/feature-specification.md)、[点简写](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.10/dot-shorthands/feature-specification.md)、[Records](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md)、[`>>>`](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.14/triple-shift-operator/feature-specification.md) |
| 语句 | §18 | [流分析](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/flow-analysis.md) |
| 模式 |  | [模式](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md)、[穷尽性](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/exhaustiveness.md) |
| 库 | §19、§6.3 | [包配置](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.8/language-versioning/package-config-file-v2.md) |
| 类型 | §15、§20 | [类型规范化](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/normalization.md)、[类型推断](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/inference.md)、[水平推断](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.18/horizontal-inference/feature-specification.md)、[基于界限的推断](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.7/inference-using-bounds/design-document.md)、[类型别名](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.13/nonfunction-type-aliases/feature-specification.md) |

## 按语言规范而不按官方的地方

下面几条官方 3.14.0 和语言规范或它的本意不同，dartc 按规范做。这些测试程序有 `// official: …` 一行，期望是手写的：

- 抽象声明给了别的默认值时，用实现的默认值（#61，dart-lang/sdk#52557）。[继承与省略实参的性质](proofs/README.md)
- 隐式协变的 `late final` 字段，写入错类型的值时检查（#63）。
- 可空的类型别名和界：`C<NullableInt, Null>` 可以，`E<NullableInt>`（界是 `Object`）不行（#64，dart-lang/sdk#64958）。
- 命名参数只是顺序不同的函数类型相等，散列也相同（#60）。
- `int` 和 `double` 在常量和运行时都按精确值比较（#58、#141，[dart-lang/sdk#64728](https://github.com/dart-lang/sdk/issues/64728)）。如 `9007199254740993 == 9007199254740992.0` 为 `false`。[运行时比较公式的证明和反例](proofs/README.md)
- 空短路延伸过显式类型参数：`receiver?.m<int>` 不调用也合法，类型是 `int Function(int)?`，接收者是 `null` 时得 `null`；括号仍结束空短路，`(receiver?.m)<int>` 是错误（#57，dart-lang/language#4817）。Dart 2.15 让类型参数成为选择器时，空短路的规则没有跟着更新；analyzer 已经这样推断类型，官方编译器拒绝。

## 函数身份的不变量

**构造器别名（#66）。** 对 `typedef A<X…> = C<S…>`，先将类的类型参数一致替换为别名的参数。只有两边参数个数相同、`S…` 正是按序传递的 `X…`、各对上界互为子类型，`A.new` 与 `C.new` 才指向同一个泛型函数。否则这个函数由别名声明和构造器共同标识。给函数施加类型实参时，身份取决于原函数和完整的有序实参列表。常量和运行时使用同一种部分应用对象，因此两条路径给出相等的函数。显式写 `A<int,…>.new` 先展开类型，直接取对应类的构造器。

反例是 `typedef A<X,Y> = C<X>`。即使返回类型都是 `C<int>`，`(A.new)<int,String>` 与 `(A.new)<int,bool>` 的第二个实参不同。若仅按返回类型区分，这两个函数就会错误合并。反过来，`typedef A<X,Y> = Pair<X,Y>` 在上界相同时是完整重命名。将 `A.new` 存为变量再施加相同实参，与常量实例化得到的函数相等；编译时与运行时使用不同闭包类曾使它们不等。

**命名形参（#60、#130）。** 固定位置形参、返回类型及泛型上界，把每个命名形参映射为 `名字 → (类型, 是否必填)`。置换声明顺序保持此映射。按名字排序后两边得到相同的列表，判等和散列都读取这个列表，故结果在置换下保持。函数提取的显示则由各名字的声明位置决定。改动同名形参的类型或必填性会破坏类型等价；仅交换两个名字的位置就能使等价类型显示出不同的文字。

`test/driver/function_identity_properties_test.dart` 穷举双参数类的 16 种别名组合和三个不同命名形参的全部六种排列。它同时检查了上述反例。构造器身份与官方 Dart 对照，命名参数的等价性使用 #60 的规范结论。

## 在 isolate 间复制 Expando（#133）

`SendPort.send` 规定同组 isolate 可以共享不可变对象，其他可发送对象按传递对象图复制。`Expando` 的约定规定键的生命周期。两者都没有规定共享常量键在新表中的项。dartc 的选择是只有进入消息复制索引的键才能激活对应的键值对。官方 3.14.0 的 JIT 和 AOT 也都清除只靠弱边可达的项，以及键随消息共享的常量项。[SendPort.send](https://api.dart.dev/dart-isolate/SendPort/send.html) · [Expando](https://api.dart.dev/dart-core/Expando-class.html)

可发送的映射在接收方重建索引时，键的 `hashCode` 可以读取同一条消息中的 `Expando`。dartc 先恢复所有 `Expando` 的索引，再执行用户的哈希函数。官方 3.14.0 在 `hashCode` 读取 `expando[this]!` 的实例上可能抛出 `IsolateSpawnException`。此处由 dartc 的复制契约决定接收方查到原值。[#133](https://github.com/medz/dartc/issues/133)

可达性规则和反例见[证明记录](proofs/README.md#expando-的消息可达性133)。

## 系统 TLS 能力（#136）

在 Dart 3.14.0 的 macOS JIT 和 AOT 上，`useCertificateChain` 接受 OpenSSL 的 `TRUSTED CERTIFICATE` 作为首张身份链证书。仅含这种标签的输入传给 `setTrustedCertificates` 或 `setClientAuthorities` 会抛出 `TlsException`。dartc 在相同入口接受和拒绝这些格式，附加的本地信任属性不会成为新的信任锚。两个入口均接受普通 PEM 证书和有密码的 PKCS #12。仅含私钥的 PKCS #12 可用于设置私钥，添加根证书或客户端 CA 的结果为空。替换身份链会抛出 `TlsException`，已安装的身份链仍可完成握手。[SDK 凭据实现](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/runtime/bin/security_context.cc)

官方 SDK 的 TLS 1.3 `keyLog` 会给出双向握手和应用流量密钥以及 `EXPORTER_SECRET`。macOS 系统 LibreSSL 无法导出这些密钥，dartc 在协商到 TLS 1.3 且请求日志时报告 `TlsException`。显式选择 `--tls-provider=boringssl` 后，三种目标均支持 TLS 1.3 的密钥日志。两种选择遵守相同的证书与主机名验证规则，要求日志不会改变协商的算法或版本。[SecureSocket.connect](https://api.dart.dev/dart-io/SecureSocket/connect.html) · [#175](https://github.com/medz/dartc/issues/175)
