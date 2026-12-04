# 已知限制

设计见 [ARCHITECTURE.md](ARCHITECTURE.md)。没有做的内容都在 [GitHub issues](https://github.com/medz/dartc/issues)，那里有例子和完成条件。

## 和官方运行时的差别

| 限制 | 何时解决 |
| --- | --- |
| 堆栈里标准库的帧，名字和行号是 dartc 自己的标准库的，不是官方补丁的 | 不改 |
| macOS 系统 LibreSSL 不提供 TLS 1.3 的流量密钥，要求 `keyLog` 的连接协商到 TLS 1.3 时会报错。只有旧版 `libssl.46.dylib` 的系统最高支持 TLS 1.2 | [#136](https://github.com/medz/dartc/issues/136) · [#175](https://github.com/medz/dartc/issues/175) |
| `NativeCallable.isolateGroupBound` 和官方稳定版一样，算完参数后报 `Encountered shared data api when functionality is disabled. Pass --experimental-shared-data` 并 abort；错误前面不带官方 VM 源文件的位置，也没有官方的崩溃堆栈（地址每次都不同） | 官方能用时再做（[#127](https://github.com/medz/dartc/issues/127)） |
| C 发来的不可修改的外部 typed data（`kUnmodifiableExternalTypedData`）在 Dart 里改不了；官方 3.14 建了不可修改的视图却把底下的数据交出去，还标成深度不可变，所以能改 | 不改，官方的错（`message_snapshot.cc` 的 `TypedDataViewMessageDeserializationCluster`） |
| 原生端口的处理函数拿到的外部 typed data 都是 `kTypedData`；官方把不可修改的给成 `kUnmodifiableExternalTypedData`，但只填了 `as_typed_data`，处理函数把它再发出去时会读到没初始化的 `peer` 和 `callback` | 不改，官方的错 |
| C 发给原生端口的 `kNativePointer` 原样交给处理函数；官方在这里 `UNREACHABLE()` 结束进程 | 不改，官方的错 |
| 终结器（`NativeFinalizer`、`Dart_NewFinalizableHandle` 等）的 C 函数在 isolate 里运行，调用 Dart API 也能用；官方在 isolate 外运行，除 `Dart_DeletePersistentHandle`、`Dart_DeleteWeakPersistentHandle` 外调用 API 会报 `expects there to be a current isolate` / `expects to find a current scope` 或崩溃。抛给终结器调用的错误（如 `Dart_PropagateError`）结束程序，不抛进 Dart | 不改，官方文档（`NativeFinalizer` 的说明）说其他 API 是未定义行为 |
| 不能发送的对象，错误的文字里没有官方的库名、私有名字的后缀和引用的路径；`(object is a …)` 那几种和官方相同 | 不改 |
| 闭包只捕获用到的变量，所以官方因为闭包带着整个上下文而拒绝发送的，dartc 可能发得出去 | 不改，官方的文档说这是 VM 的实现选择 |
| `Platform.version` 写的是 dartc，不是官方的编译日期 | 不改 |
| analyzer 和官方的差别，见 [specs](specs/README.md) | 已按官方处理 |

## 和旧编译器的差别

都不改。

| 差别 | 原因 |
| --- | --- |
| 父类的方法在子类里被抽象地重新声明成 `covariant` 时，提取出的函数的类型、参数的默认值 | 官方前端生成的转发方法的细节 |
| 提取的构造函数的文字（`Token\|constructor#…`） | 官方内部的名字 |
| 相等的 `Type` 都是 `identical` | 官方有时不是 |
| 泛型类的 `late final` 字段，赋值时检查类型 | 官方没有检查 |
| 没有实现的 `external` 成员，mixin 的在错误里写 mixin 的名字；官方写混入后的类 | 官方内部的名字 |
| `const bool.fromEnvironment('dart.vm.product')` 是 true | 和官方 AOT 相同，和 `dart run` 不同 |
