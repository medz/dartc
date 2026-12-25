## Unreleased

### ⚠️ Breaking changes

- Errors name a file of the standard library as `package:dartc_libraries/core/int.dart`, where they named it below a `/dartc` directory that does not exist.
- **Breaking change.** Programs share independent work among native threads by themselves. This was `--parallel`, experimental and off by default. Only programs that have such work hold code for it, about 4 KB. `--threads=<number>` and `CompileOptions.threads` replace `--parallel` and `CompileOptions.parallel`: they set the most threads, the calling one among them, and 1 turns it off. A pair of long sums takes 45% less time on two or more processors. ([#392](https://github.com/medz/dartc/issues/392))
- Programs for Windows import nothing of the C runtime. `DynamicLibrary.process()` still finds its functions, in every program now, and the runtime is loaded only when one is asked for.
- The tables that select a member by the class of an object take less room. dartc itself takes 4.5% fewer bytes.
- Such tables are one if they have the same members for all classes that both are for. dart_style takes 1.3% fewer bytes and dartc 2.5%.
- Builds after the first one on a machine start from what dartc keeps about the `dart:` libraries in the cache directory of the user, which makes building a small program about ten times as fast. `DARTC_CACHE` names another directory, or none if it is empty. ([#428](https://github.com/medz/dartc/issues/428))
- dartc itself takes another 21% fewer bytes: it keeps its own numbers in objects of a class instead of in records with names, each kind of which had lists and maps of its own.
- dartc no longer holds the checks of the analyzer that only warn, whose results it never told. That is 4% fewer bytes. It also leaves out what only an editor asks for, such as the references in documentation comments, for another 1.7%.
- A package that a program depends on is checked for errors once, and dartc then only looks at the functions that the program needs. Building `dart_style` takes 16% less time at first and 9% less afterwards, when it also takes a quarter less memory.
- Programs copy values between registers less often. On x64 the n-body benchmark runs 14% fewer instructions and SHA-256 of `package:crypto` 7% fewer, and dartc itself takes 0.7% fewer bytes.
- A record keeps its int and double fields as they are when it becomes an element, a key or an `Object`. They were objects of their own there, or numbers with a tag. A loop over a map with keys like `(String, int)` runs up to 35% fewer instructions, and one over a list of them 18% fewer.
- A program that can print a list or a set takes up to 4 KB less, and one with lists of many kinds of records over 10% less, since the text of a list no longer needs a `join` for each kind of element.
- Comparing a `String` with a `String?` or an `Object` goes straight to the text, past the checks for every other kind of value.
- Where a function needs more values than there are registers, dartc looks at all of it to choose the ones that stay in memory. dart_style takes 0.7% fewer bytes and dartc 1.1%. On x64, dartc runs 13% fewer instructions to build a small program again.
- What `cast` gives has one code for all lists, sets or maps that it can read, instead of one for each kind of element in them. dartc itself takes 3% fewer bytes.
- A program no longer has places in its tables for the classes of the `dart:` libraries that it does not use, which is 1 to 4 KB less for each that allocates objects.
- `dartc` installed by `dart pub global activate` now says that this way of installing does not work and names the ways that do, where it failed with a stack trace about a missing `dartc_invoke`. That command does not run the build hook that bundles the compiler. ([#518](https://github.com/medz/dartc/pull/518))
- A for-in loop over a `List` that can be of more than one class runs about half the instructions if it is a usual list, as from a literal. dartc itself runs 2% fewer to build a small program again and 4% fewer for `dart_style`.
- A function that ends with a call to a function value or to a member chosen by the class of the object jumps there, as it did to a function it names. It keeps no frame for such a call. Formatting with dart_style runs 2.5% fewer instructions, and dartc itself 2.9% fewer.
- A small function that returns several values is part of its callers, as one with a single value was. A call that chooses among the classes of an object goes straight to the function where all of them turn out to have the same one.
- On x64, arithmetic under a mask of 32 bits, such as `a + b & 0xffffffff`, runs on 32 bits and needs no mask. SHA-256 of `package:crypto` runs 17% fewer instructions.
- On x64, a loop that converts numbers or rounds them no longer waits for the trip before at each conversion. Adding up `i / (i + 1.5) - (i * 0.5).floorToDouble()` takes a fifth of the time, and scaling the elements of a `Float32List` a quarter.
- `round`, `roundToDouble`, `floor` and `ceil` of a double are operations of their own to dartc, and on ARM64 one instruction. On x64 they take 40% to 45% of the time.
- An element that lies as far below the counter of a loop as one that was just read needs no check of its own, such as `words[i - 7]` after `words[i - 2]`. SHA-256 of `package:crypto` runs 5% fewer instructions.
- Loops over typed data that shift or multiply elements of up to 32 bits, or compute with those of a `Float32List`, take several elements at once. Scaling a `Float32List` or shifting a `Uint32List` on x64 takes an eighth of the time or less, and multiplying the elements of an `Int32List` less than half.
- Two shifts that turn a word of 32 bits, such as `x >>> 7 | x << 25 & 0xffffffff`, are one instruction where the high half of `x` is known to be zero. SHA-256 of `package:crypto` runs 12% fewer instructions on x64 and 15% fewer on ARM64, and one that is a single class 20% and 23% fewer.
- A small loop over a `List` that can be of more than one class asks once, before it starts, whether it is a usual list, as from a literal, and then runs a copy that reads the elements itself. Finding a number in a `List<int>` takes a fifth of the time, and comparing two of them an eighth.
- A mask with a small number or of 32 bits no longer counts as an instruction of its own where the compiler decides whether a call becomes the body of its function. ChaCha20 runs 31% fewer instructions, and dartc itself is 9 KB smaller.
- A small function that only calls other small ones, such as an accessor that reads four elements of an `Int32List`, is part of the loop that calls it, with all that it calls. Loops over a list wrapped in an extension type or a class take up to half the time.
- A read or write of one element of a typed list is no longer a call outside of loops either, where the calls of a function are all of this kind and it needs a frame for nothing else. A quarter round of ChaCha20 written as a function of a `Uint32List` takes a sixth of the time.
- A long function that computes with many `Int32x4` or other small objects keeps them in registers, where it allocated them once the compiler had seen 2,048 values in it, even if most of them were gone. ChaCha20 over two blocks at once takes a quarter of the time.
- A division by a number, such as `x ~/ 10` or `x % 7`, takes less than half the time in a loop, where a product takes its place. `int.toString` takes a quarter less time.
- The table that tells the collector where the references of each frame are takes less room, as what most frames share comes first in it. Programs take up to 0.2% fewer bytes.
- `String.fromCharCodes` copies the bytes of a `Uint8List` as a block, which takes a twentieth of the time.
- `base64.decode` reads the four characters of a group at once, which takes less than a fifth of the time.
- `int.parse` and `int.tryParse` read up to 18 decimal digits in one loop, which takes less than half the time.
- The operators `&`, `|`, `^`, `<<`, `>>` and `>>>` of an int and `&`, `|` and `^` of a bool throw a `TypeError` for an operand of another type where the left operand is `dynamic`. They took its address or its bits for a number, and an int with a bool or null crashed.
- The result of `remainder` and `clamp` on numbers has the `int` or `double` type that its operands give it, where `y ^ (y - x.remainder(7))` was not supported.
- A variable that takes the type `Never?` from its initializer, as from `firstOrNull` of an `Iterable<Never>`, keeps it, so extension members apply to it. It was dynamic, and each of its uses threw a `NoSuchMethodError`. ([#611](https://github.com/medz/dartc/issues/611))
- dartc accepts a call of a function whose value is that of a null-aware call on a `Null`, such as `() => none?.close()`. ([#612](https://github.com/medz/dartc/issues/612))
- dartc accepts a closure in a static method or a factory constructor that writes a field of an object of the same class, such as `(value) => counter.count = value`, where it said "Not supported yet: a function with a result of type Null".
- dartc no longer fails on a program that copies the elements of a list and allocates nothing. ([#610](https://github.com/medz/dartc/issues/610))
- `isEmpty`, `isNotEmpty`, `last` and `forEach` of a usual list read it themselves, where each asked for its length and elements by the class of the object. Formatting with dart_style runs 4.9% fewer instructions and dart_style takes 0.8% fewer bytes. A `forEach` over a list of numbers, which took several times as long as with the official `dart`, is now faster than that.
- Objects of generic classes share the types that a program makes for them while it runs, where each took 128 bytes for one of its own. A program with 200,000 small generic objects of this kind takes half the memory and a third of the time, and dartc itself 0.5% fewer bytes.
- A test or cast of a value of the type `FutureOr<T>?` to `FutureOr<T>` tells whether `T` takes null. In functions that several types share, such as `Completer.complete`, it refused null for a `Completer<void>` once the program also had a `Completer<Object?>`, and elsewhere it took null for a `FutureOr<int>`.
- A program gives memory back to the system after a peak that is over. One that built four million objects once and then only small lists stayed at 366 MB and now goes down to 47 MB. One that needs its peak again and again keeps it.
- On Linux and macOS, several threads mark the live objects of a heap of 8 MB or more while the program waits for its collector. Formatting a large file with dart_style takes 27% less time on four processors, and dartc itself 12% less to build it. Programs with at least 128 KB of machine code have this, for about 3.5 KB. `--threads=4` gives it to a smaller one, and `--threads=1` to none.
- What a throw looks up to leave a function takes a byte less for each run of functions that it leaves in the same way. dart_style takes 3 KB less.
- **Programs use several threads by themselves.** `--threads=<number>` and `CompileOptions.threads` set the most threads and replace `--parallel` and `CompileOptions.parallel`; 1 turns it off. Only programs with independent work hold code for it, about 4 KB, and a pair of long sums takes 45% less time. ([#392](https://github.com/medz/dartc/issues/392))

### 🌍 Platforms

- **Windows programs import nothing of the C runtime.** `DynamicLibrary.process()` still finds its functions, and the runtime is loaded only when one is asked for.

### ⚡ Speed

- **Building a small program again is about ten times as fast**, from what dartc keeps about the `dart:` libraries in the user's cache directory. `DARTC_CACHE` names another directory, or none if empty. ([#428](https://github.com/medz/dartc/issues/428))
- **Packages are checked for errors once.** Building `dart_style` takes 16% less time at first and 9% less afterwards, with a quarter less memory.
- **The collector marks with several threads** on Linux and macOS, for heaps of 8 MB or more. Formatting a large file with dart_style takes 27% less time on four processors.
- **Calls are cheaper.** Tail calls of function values and members jump, and more small functions, also ones that return several values, become part of their callers. Loops over a list wrapped in a class or extension type take up to half the time.
- **SHA-256 and ChaCha20 run far fewer instructions** through 32-bit arithmetic, rotates and better register use. SHA-256 of `package:crypto` runs 17% fewer for masked arithmetic and 12% fewer for rotates on x64.
- **Loops over typed data take several elements at once.** Scaling a `Float32List` or shifting a `Uint32List` on x64 takes an eighth of the time or less.
- **Typed data is read and written without extra work.** Views hold the address of their first element, single accesses are no longer calls, and more index checks are left out.
- **Loops over a `List` of any class run faster.** Finding a number in a `List<int>` takes a fifth of the time, and `forEach` over numbers is now faster than with the official `dart`.
- **Number conversions and rounding are faster on x64.** `round` and `floor` of a double take 40% to 45% of the time.
- **Faster core methods:** `String.fromCharCodes` (a twentieth of the time), `base64.decode` (a fifth), `int.parse` (half) and division by a number in loops (half).
- **Less copying between registers.** The n-body benchmark runs 14% fewer instructions on x64.

### 📦 Size

- **dartc is much smaller:** 21% fewer bytes from its own data, 4% from analyzer checks it never reported and 4.5% from member tables, among others.
- **Programs are smaller too.** Unused `dart:` classes leave the tables, printing lists and sets takes up to 4 KB less, and member tables are shared.
- **The frame tables of the collector take less room**, so programs take up to 0.2% fewer bytes. What a throw looks up is smaller too: 3 KB less for dart_style.
- **Date code no longer carries a regular expression engine**, over 100 KB of about 141 KB, and Windows programs that use files or directories lose it too. UTC-only programs also drop time zones, another 10 KB.

### 🧠 Memory

- **Memory goes back to the system after a peak.** A program that stayed at 366 MB after building four million objects once now goes down to 47 MB.
- **Generic objects share their run-time types.** A program with 200,000 small ones takes half the memory and a third of the time.

### 🐛 Fixes

- **An error of `onCancel` reaches who cancels, or else the zone.** It was lost where nobody waited for the cancel, as in `asFuture`, and `addStream` reported it as its own. ([#624](https://github.com/medz/dartc/issues/624), [#625](https://github.com/medz/dartc/issues/625))
- **Zones run the callbacks that they are given.** Those of `scheduleMicrotask`, `createTimer` and `createPeriodicTimer` go through `run` or `runUnary`, once, and their errors to the handler of the zone. ([#623](https://github.com/medz/dartc/issues/623))
- **`Future.onError` takes each result of the static type**, such as a double for a `Future<num>` that is a `Future<int>`. ([#638](https://github.com/medz/dartc/issues/638))
- **An error whose `toString` throws ends only its isolate**, not the process. `SendPort.send` takes an `Isolate`. ([#618](https://github.com/medz/dartc/issues/618), [#619](https://github.com/medz/dartc/issues/619))
- **`List.copyRange` asks of each element whether the target can hold it**, not of the list. ([#629](https://github.com/medz/dartc/issues/629))
- **Views follow what they show.** `elementAt` and `last` of a cast set or queue cast one element, the keys of `asMap()` follow the list, and an iterator over the values of a `SplayTreeMap` keeps its `current`. ([#630](https://github.com/medz/dartc/issues/630), [#631](https://github.com/medz/dartc/issues/631), [#632](https://github.com/medz/dartc/issues/632))
- **`RegExp` has two more groups of ECMAScript:** `(?i:a)` changes flags for a part of a pattern, and groups in different alternatives can share a name. A Unicode pattern that starts between the two units of a character starts with that character. ([#633](https://github.com/medz/dartc/issues/633), [#634](https://github.com/medz/dartc/issues/634))
- **URIs without a host keep their first slash:** `s:a/..` is `s:/`. `host` keeps the brackets of an address of a version after 6, and the default port as an argument is the same as none. ([#635](https://github.com/medz/dartc/issues/635), [#636](https://github.com/medz/dartc/issues/636), [#637](https://github.com/medz/dartc/issues/637))
- **`remainder` and `clamp` on numbers have `int` or `double` types**, so `y ^ (y - x.remainder(7))` compiles.
- **`dart pub global activate` now explains itself:** `dartc` says this way of installing does not work and names the ways that do. ([#518](https://github.com/medz/dartc/pull/518))
- **Pipes and large files no longer stop a program** that uses the methods of `File` and `RandomAccessFile` that return a future. One that wrote a pipe with a name and then read it waited for ever, and to read 200 MB held up timers and connections for 80 ms, now 2 ms at a time. `flush` still waits for the device. ([#617](https://github.com/medz/dartc/issues/617), [#648](https://github.com/medz/dartc/issues/648))
- **`File.writeAsString`, `writeAsBytes` and `openWrite` open the file for writing alone.** A pipe without a reader took what they wrote and lost it.
- **HTTP bodies of the wrong length fail once**, where the program hears of it. A second error reached nobody and could end a server. The other side sees that a short body was cut off. ([#613](https://github.com/medz/dartc/issues/613), [#614](https://github.com/medz/dartc/issues/614))
- **`HttpResponse.done` and `close` complete when the client goes away.** They never did. ([#615](https://github.com/medz/dartc/issues/615))
- **`request.pipe(response)` sends the whole body back.** It sent none.
- **The head of an HTTP message goes out at the first write**, within a millisecond, as the documentation says. It waited for 8 KB, a `flush` or the end.
- **An error that `badCertificateCallback` throws is that of the connection.** It was uncaught, and the connection never completed. ([#620](https://github.com/medz/dartc/issues/620))
- **A `Socket` given to `SecureSocket.secure` or `secureServer` takes no more data.** What went to it could go around the encryption. ([#621](https://github.com/medz/dartc/issues/621))
- **A secure socket closed just after the other side did ends without an error** if it sent and has everything. ([#622](https://github.com/medz/dartc/issues/622))
- **Futures that a `whenComplete` action returns keep their error in an error zone**, as `runZonedGuarded` makes one, and so do those of another kind that `then` gets. The future that waited for them never completed.
- **`Timer.periodic` with a period of zero lets other timers go off.** They waited for ever.
- **`Process` finds a program in the `PATH` of its `environment` argument** on Linux. It looked at that of the calling program. ([#661](https://github.com/medz/dartc/issues/661))
- **`Socket.remoteAddress` throws once the socket is closed**, `InterfaceAddress.broadcast` is null for IPv6 alone, a class that extends `FileSystemEntity` inherits `delete`, and `HttpClient` throws an `HttpException` for a proxy configuration that names nothing. ([#627](https://github.com/medz/dartc/issues/627), [#628](https://github.com/medz/dartc/issues/628), [#626](https://github.com/medz/dartc/issues/626), [#616](https://github.com/medz/dartc/issues/616))

### 🚧 Known issues

- **A client `SecureSocket` on macOS** that is neither read to its end nor destroyed keeps the program running. [What this means](https://github.com/medz/dartc/blob/main/README.md#know-what-to-expect).
- A program that shows the parts of a date no longer carries a regular expression engine, which was over 100 KB of about 141 KB. One that only uses UTC carries no time zones either and is another 10 KB smaller. Programs for Windows that use files or directories lose the same engine, over 100 KB.
- HTTP clients, web sockets and cookies no longer carry a regular expression engine either, nor does `Process` on Windows: each program is about 100 KB smaller.
- An access to a typed list or a `ByteData` no longer adds where the view begins, since each view holds the address of its first element. Loops over them take up to a fifth less time, and `dart_style` 0.1% fewer bytes. It also compares its index once, with a number in memory, where a write compared it twice.
- A program that uses `Isolate.run` or a `ReceivePort` no longer holds a way to call each of its functions that takes one argument. Only a program that gives a `RawReceivePort` a handler does.
- A known limit of secure connections: on macOS a client `SecureSocket` that is neither read to its end nor destroyed keeps the program running. [What this means](https://github.com/medz/dartc/blob/main/README.md#know-what-to-expect).
- `clear` of a set empties it at once, where it removed one element after the other, and removing the key that was added last leaves nothing behind. Walking a large document of `package:yaml`, which makes a small set for each lookup, takes a quarter less time.

## [0.8.5](https://github.com/medz/dartc/compare/v0.8.4...v0.8.5) — 2026-12-25

- A program builds that uses a function of C as an object and also calls a function value with as many arguments of types that the function of C cannot take, as `Stream.fold` does. dartc stopped with "Bad state: No element". ([#583](https://github.com/medz/dartc/issues/583))

## [0.8.4](https://github.com/medz/dartc/compare/v0.8.3...v0.8.4) — 2026-12-25

Fixes of what [necessarylion](https://github.com/necessarylion) reported. The first one made programs that were built without a word go wrong: build them again.

- A branch or conditional expression whose arms join different numbers of strings, or make records with different numbers of fields, such as `short ? '$a$b' : '$a$b$c'`, gave the result of the first arm for both. With the arms the other way round dartc stopped with a `RangeError`. All releases since 0.8.0 have this error. ([#577](https://github.com/medz/dartc/issues/577))
- dartc no longer stops with a `TypeError` for an `async`, `async*` or `sync*` function in a generic class or function that is used with many types. ([#576](https://github.com/medz/dartc/issues/576))
- A variable that a `switch` has tested for `null` can be promoted to an extension type by a later case, as `package:sqlite3` does. dartc refused such programs. ([#575](https://github.com/medz/dartc/issues/575))

## [0.8.3](https://github.com/medz/dartc/compare/v0.8.2...v0.8.3) — 2026-12-25

Fixes of 0.8.0 to 0.8.2. The first two made programs that were built without a word go wrong: build them again.

- A program could be given the same memory twice after a list in it grew, so that the contents of live objects changed or the program crashed. ([#567](https://github.com/medz/dartc/pull/567))
- A program whose loop catches an error of a call and later passes a method as a function value, such as `call(shape.describe)`, no longer crashes with a segmentation fault. dartc built it without a word. ([#552](https://github.com/medz/dartc/pull/552))
- dartc no longer fails with "Null check operator used on a null value" for a loop over typed data that computes a number from an element and then does not use it. ([#548](https://github.com/medz/dartc/pull/548))
- dartc no longer fails with "Bad state: Too many elements" for a program that imports `dart:io` and takes the `address` of a typed list.
- dartc no longer fails with a `RangeError` or "Not supported yet" for a call of a function value whose static type rules out some of the functions that it could be, such as generic functions. ([#561](https://github.com/medz/dartc/pull/561))

## [0.8.2](https://github.com/medz/dartc/compare/v0.8.1...v0.8.2) — 2026-12-25

- On Linux, a client with its own certificate that judges an untrusted server with `onBadCertificate` or `HttpClient.badCertificateCallback` asks before it sends that certificate. The server got it even where the callback then rejected the server. The private key was not sent. ([#521](https://github.com/medz/dartc/pull/521))
- On Windows with TLS 1.3, a client no longer sends its certificate to a server that it rejects. ([#530](https://github.com/medz/dartc/pull/530))
- **Windows with TLS 1.2 is still affected.** There a client with a certificate sends it before it has judged the server, with or without such a callback, so a server that it rejects gets the certificate, not the private key. To keep the certificate from such a server, set `SecurityContext.minimumTlsProtocolVersion` to `TlsProtocolVersion.tls1_3`.
- A program with isolates and `NativeCallable.isolateLocal` that was compiled with `--no-simplify-mir` no longer aborts when C calls back. ([#524](https://github.com/medz/dartc/pull/524))
- Pausing a `Socket` in its data callback and making it secure within the same call no longer hangs. ([#526](https://github.com/medz/dartc/pull/526))

## [0.8.1](https://github.com/medz/dartc/compare/v0.8.0...v0.8.1) — 2026-12-25

- Programs that allocate start on Linux machines with less than about 13 GB of memory and swap space. They aborted there without a word, and so did dartc itself. ([#498](https://github.com/medz/dartc/pull/498))
- A program that finds no memory for its heap says so. On Linux and macOS it then ends with exit code 1, as when its stack is exhausted, where it was aborted before.

## [0.8.0](https://github.com/medz/dartc/compare/v0.7.0...v0.8.0) — 2026-12-24

One new compiler builds everything, with standard libraries written for it. dartc itself now runs on six desktop systems, and it makes libraries for iOS and Android.

### Before you upgrade

- **Breaking change.** One compiler builds every executable, object, static library and shared library on every target. What it does not support is refused with its position. Remove `--only-ssa`, `--require-ssa`, `--report-backend`, `--no-ssa`, `--experimental-ssa` and `--workers`, and the `ssa` and `workers` arguments to `CompileOptions`. ([#274](https://github.com/medz/dartc/issues/274))
- **Breaking change.** An isolate that exhausts its stack ends. It runs no `catch` or `finally` first, so `on StackOverflowError` no longer catches it, as the language specification has it. The main isolate ends the program with exit code 1, and other isolates go on. ([#424](https://github.com/medz/dartc/issues/424))
- **Breaking change.** On macOS, secure servers have TLS 1.2 without a choice of protocol (ALPN), and neither side tells its keys. They use the public libraries of the system now, not its LibreSSL. A connection that asks for more fails with a `TlsException` before it begins. Clients have TLS 1.3 and ALPN. [What each system can do](https://github.com/medz/dartc/blob/main/README.md#know-what-to-expect)
- **Breaking change.** `compileProgram` and `compileLibrary` build for the machine that they run on if `CompileOptions` names no target, as the command does. They built for macOS ARM64 before. ([#275](https://github.com/medz/dartc/issues/275))
- **Breaking change.** The record that `compileLibrary` returns also has `linkedNames`, the import library of a Windows DLL. A pattern that takes the record apart has to name it.
- **Breaking change.** `CompileOptions.simplifies` replaces `optimizations` and the `Optimization` values, most of which did nothing.
- **Breaking change.** `package:dartc_compiler` is gone. Embed the compiler through `package:dartc`. ([#274](https://github.com/medz/dartc/issues/274))

### Platforms

- Releases and `package:dartc` hold dartc itself for Intel Macs and for Windows on ARM64 and x64 too. ([#275](https://github.com/medz/dartc/issues/275))
- `--target macos-x64` and `Target.macosX64` build executables, objects, static and shared libraries for Intel Macs. ([#220](https://github.com/medz/dartc/issues/220))
- `--target windows-x64` and `windows-arm64` build them for Windows. A DLL comes with the import library that linkers read. ([#219](https://github.com/medz/dartc/issues/219), [#221](https://github.com/medz/dartc/issues/221))
- `--target ios-arm64` and `ios-simulator-arm64` build objects and static libraries for an app to link. ([#403](https://github.com/medz/dartc/issues/403))
- `--target android-arm64` and `android-x64` build shared libraries for an app to load through JNI, and objects and static libraries for the NDK to link. ([#403](https://github.com/medz/dartc/issues/403))
- Not verified on physical devices: `ios-arm64` and `android-arm64`. Their libraries are linked into apps by the tools of Apple and Android, but no device has run them for this release. The iOS Simulator and an x86-64 Android emulator run the same apps. ([#403](https://github.com/medz/dartc/issues/403))

### Standard libraries

- The `dart:` libraries are written anew for this compiler, in Dart, on every target: `async`, `collection`, `convert`, `core`, `developer`, `ffi`, `io`, `isolate`, `math` and `typed_data`. They follow the public declarations of Dart 3.14 and their documentation, and co19 checks them. JavaScript interop and `dart:mirrors` stay out of scope. ([#274](https://github.com/medz/dartc/issues/274))
- `Isolate.packageConfig` and `Isolate.resolvePackageUri` find the packages of the configuration that `DARTC_PACKAGE_CONFIG` names when the program runs. ([#379](https://github.com/medz/dartc/issues/379))
- An isolate that ends closes the files, sockets and pipes that it left open.

### Compiler

- `--split` writes the libraries that a program imports deferred to files that it loads when they are needed, for executables. ([#288](https://github.com/medz/dartc/issues/288))
- `--parallel` and `CompileOptions.parallel` let a program run independent work on native threads. Experimental, and off by default. ([#392](https://github.com/medz/dartc/issues/392))
- Reading a function through a wider type argument no longer throws. Its arguments are checked when it is called. ([#425](https://github.com/medz/dartc/issues/425))
- The official `dart` can build dartc from a checkout, without an earlier dartc. ([#274](https://github.com/medz/dartc/issues/274))

### Size and speed

- Members of classes that a program never makes are left out of it. On Linux x64, `dart_style` 3.1.14 has 2,522,792 bytes, against 4,389,552 from 0.7.0. ([#449](https://github.com/medz/dartc/pull/449))
- Programs that need nothing of the C library start directly from the kernel on Linux, without a loader or shared libraries. A program that prints one line has 1,344 bytes there on x64, against 82,736 from 0.7.0. ([#419](https://github.com/medz/dartc/pull/419))
- On macOS ARM64 the eight benchmark programs run faster than from 0.7.0 with no more memory: `markdown` in 27 ms against 51 ms, `dart_style` in 121 ms against 133 ms. [Measurements](https://github.com/medz/dartc/blob/main/bench/README.md#results)

### Fixes

- `ProcessSignal.watch` tells every isolate that listens of a signal, as `dart:io` documents, and a signal that one isolate watches no longer ends a Linux program that has other isolates or threads of C. The signal does again what it did before once the last listener cancels or its isolate ends, on macOS too. ([#443](https://github.com/medz/dartc/pull/443))

### Known issues

- A large program does not build in less time than with 0.7.0 yet, though with less work. Building `dart_style` on Linux x64 executes 142 billion instructions, against 179 billion with 0.7.0, and needs 1,178 MiB at its peak, against 1,355 MiB. On a shared machine six builds took 40 to 72 s, against 38 to 49 s with 0.7.0. ([#428](https://github.com/medz/dartc/issues/428))
- On Android, secure connections need OpenSSL as `libssl.so.3` and `libcrypto.so.3`, which the system does not have.
- `Isolate.spawnUri` cannot run a script, since a compiled program does not hold it.

## [0.7.0](https://github.com/medz/dartc/compare/v0.6.2...v0.7.0) — 2026-12-12

### Compiler

- Mixed builds are the default on macOS ARM64. The SSA compiler builds the functions it supports in executables, object files and static libraries, and the existing compiler builds the rest. When SSA refuses a program, the existing compiler builds all of it. `--no-ssa` and `CompileOptions(ssa: false)` use the existing compiler alone. `CompileOptions.experimentalSsa` is now `CompileOptions.ssa`; `--experimental-ssa` is still accepted.
- `--asset <id>=<path>|system:<name>|process` supplies the code assets that `@Native` functions and `DynamicLibrary.codeAsset` name. Library files the executable references are copied to `lib/` beside it and loaded from there wherever the executable is moved. `--report-assets` lists each ID and where it is found. `@DefaultAsset` now gives the asset ID of a library's `@Native` functions, as `dart:ffi` documents. ([#367](https://github.com/medz/dartc/issues/367))
- Executables run the build hooks of the packages they depend on. dartc compiles each `hook/build.dart` itself, so no Dart SDK is needed, runs it for the target, and places the code assets it supplies like `--asset` ones, which win for the same ID. Hook executables and outputs are kept in `.dart_tool/dartc/` while their sources, inputs and dependencies stay the same. `--no-hooks` skips them. Link hooks are not run, as with `dart run`. ([#368](https://github.com/medz/dartc/issues/368))

### Runtime and output

- The macOS ARM64 SSA backend can allocate escaping objects on a collected heap. Mixed builds share the layout for supported objects crossing between the two backends. ([#354](https://github.com/medz/dartc/pull/354), [#372](https://github.com/medz/dartc/pull/372))
- Both backends now use the shared object writers and linkers for macOS ARM64, Linux ARM64, and Linux x64. Passing `-o` also creates missing parent directories. ([#381](https://github.com/medz/dartc/pull/381), [#377](https://github.com/medz/dartc/pull/377))
- Ready timers and isolate messages get an opportunity to run between I/O batches. This fixes a macOS failure where Dox could fill the server's listen queue while opening connections. ([#387](https://github.com/medz/dartc/issues/387), [#388](https://github.com/medz/dartc/pull/388))

### Known issue

- Dox's macOS TLS asset check is separate from the connection handling fix and remains tracked in [Dox #661](https://github.com/dartondox/dox/issues/661).

## [0.6.2](https://github.com/medz/dartc/compare/v0.6.1...v0.6.2) — 2026-12-09

### Compiler and runtime

- `Uri.base` now resolves the current working directory even when a program does not otherwise use `dart:io`. ([#323](https://github.com/medz/dartc/pull/323))
- The garbage collector reuses freed large-object blocks up to 1 MiB. This reduces repeated mappings for allocations of the same size while allowing larger blocks to return to the operating system immediately. ([#289](https://github.com/medz/dartc/pull/289))

### Experimental macOS ARM64 backend

- `--experimental-ssa` can now build supported executables and static libraries as well as object files. Use `--report-backend` to see which backend built an executable and why it fell back, or `--require-ssa` to require full SSA compilation. `--workers` and `CompileOptions.workers` control parallel compilation. ([#291](https://github.com/medz/dartc/pull/291), [#292](https://github.com/medz/dartc/pull/292), [#304](https://github.com/medz/dartc/pull/304))
- The backend can keep top-level integer bindings per isolate, compile local record projections directly from their fields, and emit a hardware square root for `dart:math.sqrt`. A C-exported `double root(double x) => sqrt(x)` compiles to two ARM64 instructions. ([#294](https://github.com/medz/dartc/pull/294), [#321](https://github.com/medz/dartc/pull/321), [#327](https://github.com/medz/dartc/pull/327))

### Distribution

- Each macOS ARM64, Linux ARM64 and Linux x64 release archive has a matching JSON manifest with its SHA-256 and the build IDs and hashes of the compiler and shared library. The same manifest ships beside the shared library in the pub package. ([#325](https://github.com/medz/dartc/pull/325))

### Known issue

- **Experimental SSA executables on macOS ARM64 can read the wrong return value from a top-level `double` getter.** For example, with `double get value => sqrt(16);`, a subsequent `sqrt(value)` can produce a value other than `2.0`. Use the default backend for affected programs, or make the getter an ordinary function (`double value() => sqrt(16);`) and call `sqrt(value())`. ([#328](https://github.com/medz/dartc/issues/328))

## [0.6.1](https://github.com/medz/dartc/compare/v0.6.0...v0.6.1) — 2026-12-07

### Performance

This release improves UTF-8 processing, garbage collection, and native code generation on the default compiler path.

- **Faster UTF-8 encoding and decoding.** The codec processes common byte and code-unit sequences in batches. In the Linux ARM64 codec benchmark, mixed-text decoding went from 184 to 551 MB/s, and ASCII decoding from 224 to 2,776 MB/s. These are codec throughput measurements, not whole-program speedups. Tests compared output, exceptions, and error offsets with the Dart SDK across 30,000 generated inputs, including malformed input and sequences split across chunks. ([#287](https://github.com/medz/dartc/pull/287))
- **Lower peak memory during self-compilation.** The garbage collector caps the young generation at 32 MiB and triggers full collections based on growth in live heap usage. The change reduced peak memory by about one-third in the reported self-compilation benchmark. ([GC change](https://github.com/medz/dartc/commit/b3dbb3c4))
- **Less work in common operations.** String comparisons, `StringBuffer` writes, and integer-keyed map and set operations use simpler paths. Code generation also replaces signed division by two with a shift when it can prove the dividend is even. ([#231](https://github.com/medz/dartc/pull/231))

### Experimental: native SSA backend

On macOS ARM64, `--experimental-ssa` can compile a limited subset of top-level integer functions to Mach-O object files. The preview covers locals, branches, and direct calls between supported functions. The default compiler path is unchanged. ([#284](https://github.com/medz/dartc/pull/284))

### Platforms

The supported targets are unchanged: macOS ARM64, Linux ARM64, and Linux x64.

### Acknowledgments

Thanks to AJ (@necessarylion) for his work on [Dox](https://github.com/dartondox/dox). Dox is exactly the kind of real-world Dart workload I want dartc to improve for, beyond small benchmarks.

## [0.6.0](https://github.com/medz/dartc/compare/v0.5.0...v0.6.0) — 2026-12-04

- The pub package ships self-hosted compiler libraries for macOS ARM64, Linux ARM64 and Linux x64. Both the Dart compilation API and the package CLI use the bundled compiler.
- The compiler is written anew; [ARCHITECTURE.md](ARCHITECTURE.md) tells how it works. Correct programs no longer depend on what an optimizer can prove, and each is checked against the official runtime.
- Deferred libraries ship in the same image; await `prefix.loadLibrary()` before accessing its members. The compiler handles variables of type `Never`, `external` declarations and SIMD values. Stack traces can show function names and source lines.
- `Isolate.run` works in a Dart static library called from C; `Isolate.spawnUri` is unsupported, even for the current program. Unicode-mode regular expressions recognize property escapes. The collector handles `Expando` and `WeakReference`, and both Dart and native finalizers can run for collected objects. [Release checks and limitations](README.md#know-what-to-expect)
- Programs use `dart:io` for files and standard I/O, subprocesses, signals, gzip and zlib compression, and filesystem watching.
- `dart:ffi` calls C, is called by C, and has structs, unions and arrays. C posts to ports and has native ports, concurrent ones too, through `NativeApi`, and `Handle` and the functions of `dart_api_dl.h` (version 2.7) work, as do weak and finalizable handles, external typed data from C, and `NativeCallable.listener` with `Handle`. [LIMITS.md](https://github.com/medz/dartc/blob/v0.6.0/LIMITS.md) lists where they differ from the official runtime, and why.
- Targets are macOS ARM64, Linux ARM64 and Linux x64. Intel Macs are no longer supported.
- `--kind` is `exe` unless told otherwise; it was `object`.
- `package:dartc/compiler.dart` has `compileProgram` and `compileLibrary` in place of `Compiler`. The libraries for parts of the old compiler are gone. `package:dartc/interop.dart` has only `Export`.

## [0.5.0](https://github.com/medz/dartc/compare/v0.4.0...v0.5.0) — 2026-10-31

This release adds generic classes, automatic memory reclamation, native-library export declarations and Intel Mac support. Native compiler downloads now work as a single executable. Dart language and standard-library support remains incomplete; see the [versioned specification tracker](https://github.com/medz/dartc/tree/v0.5.0/specs) for supported behavior and gaps.

### Features

- Support generic class instances and const objects, constructor type inference, runtime type-argument checks and generic object patterns.
- Add class modifiers and sealed-class exhaustiveness checking, covariant instance parameters and fields, abstract instance fields, and field-type inference from initializers and interfaces.
- Improve generic call inference using declared bounds and callback context. Support user-defined relational operators in patterns and indexed assignments through `super`.
- Add core error and exception classes. Invalid integer/double parsing, integer division and modulo by zero, supported type checks, invalid character codes and unsupported list mutations now throw catchable Dart errors or exceptions. Preserve the first stack trace attached to an `Error`.
- Add Intel Mac (`macos-x64`) compiler and executable support alongside macOS ARM64 and Linux ARM64/x86-64.
- Export functions and scalar read-only data with `@Export<T>` for macOS and Linux object files, static libraries and shared libraries on ARM64/x86-64. Generate matching C/C++ headers, including mixed integer, double, boolean and pointer signatures.
- Embed required library sources in native compiler binaries, so the compiler can be moved without an accompanying `lib/` directory. Include `package:dartc/export.dart` for native-library projects.
- Report source diagnostics on stderr with file, line, column and source text, including errors in imports and parts. Help and successful build output use stdout.

### Fixes

- Reject output paths that would overwrite source files or package configuration, including symbolic links, hard links and case aliases. Create missing output directories in native builds.
- Preserve source BOMs and handle malformed UTF-8 consistently; reject invalid UTF-8 in package configuration and process arguments.
- Preserve double NaN identity, signs and payloads, including target-specific constants during cross-compilation.
- Fix macOS library export-name encoding and static-archive alignment for Darwin linkers.
- Distinguish bound-method runtime signatures during function type checks.

### Performance

- Reclaim unreachable managed objects, reuse freed storage and release empty allocation regions instead of retaining all allocations until process exit.
- Improve polymorphic calls, ARM64 double register use, common string operations and small pure calls.
- Reduce repeated package lookups, liveness analysis and compiler-buffer allocation during compilation.

### Upgrading from 0.4

- Replace the previous native installation with the 0.5.0 archive. Its `bin/dartc` can be copied anywhere on `PATH`; no adjacent `lib/` directory is required.
- Replace `--export` and `Pointer.fromFunction` export bindings with `@Export<T>` declarations from `package:dartc/export.dart`. Use `--header` to choose the generated header path.
- The SDK-hosted package and source development now require Dart SDK `^3.13.7`.
- The old bootstrap-validation, benchmark and fuzz commands are no longer distributed. Source development uses the standard Dart package tools.

## [0.4.0](https://github.com/medz/dartc/compare/v0.3.0...v0.4.0) — 2026-10-29

This release adds Linux x86-64 binaries and expands native Dart programs with class hierarchies, enums, custom operators, doubles and synchronous exceptions. It remains an early preview, with Dart SDK 3.13.7 as the behavior reference.

### Features

- **Platforms:** add Linux x86-64 executables and a native compiler archive alongside macOS ARM64 and Linux ARM64. All three targets can compile the compiler and generate executables for the other targets.
- **Classes:** support non-generic abstract classes, inheritance and interfaces, including inherited fields, implementation dispatch, `super` access and constructor chains.
- **Constructors:** add primary constructors, declaring parameters, `super` parameters, factories, const factories and factory redirection. Support constructor function values and contextual dot shorthands for supported constructors and static members.
- **Enums:** support simple and enhanced non-generic enums, with fields, constructors, methods, `values`, `index`, `name` and exhaustive switches.
- **Operators:** support user-defined binary and unary operators, `[]` and `[]=`, including subclass dispatch, compound assignment and increments. `operator ==` remains a language implementation gap.
- **Function values:** accept optional positional and named parameters, preserve target defaults and check structural function types. Non-generic closures inside generic functions can capture enclosing type arguments as well as values.
- **Numbers:** add native double literals, arithmetic, mixed numeric values, decimal parsing, shortest round-trip formatting, conversions and constants.
- **Exceptions:** support synchronous `throw`, `try`/`on`/`catch`/`finally` and `rethrow`, including cleanup during returns and jumps. Add `StackTrace.current`, `StackTrace.fromString` and `StackTrace.empty`.
- **Variables:** support lazy `late` locals, captured variables, top-level/static variables and typed instance fields, including final assignment and reentrant initialization checks.

### Fixes

- Integer division or modulo by zero on ARM64 now terminates before later side effects instead of producing a value. Runtime errors still cannot be caught as Dart exceptions.
- Indexed assignments preserve separate read/write index conversions, short-circuiting and evaluation order when user-defined operators participate.
- Non-returning calls remain non-returning in native code. Return inference and missing-return checks account for null-aware elements and empty `List<Never>` spreads.
- Setter and `[]=` return types accept aliases resolving to `void`; invalid return types are checked even in unused declarations. Constructor function signatures retain inferred field and super parameter types.

### Upgrading from 0.3

Replace the complete native archive, keeping its `bin/` and `lib/` directories together. The runtime ABI changes from 14 to 17; compiler, runtime, layout and standard-library files must come from the same release.

For a source build, use the 0.4.0 native compiler for your host as the bootstrap seed. A 0.3 compiler does not understand all the syntax now used by dartc itself:

```sh
dart tool/bootstrap.dart --seed /path/to/dartc-0.4.0-macos-arm64/bin/dartc
```

The SDK-hosted package can be updated with `dart pub global activate dartc 0.4.0`. Language implementation remains incomplete; detailed behavior and gaps are in [specs](https://github.com/medz/dartc/tree/v0.4.0/specs).

## 0.3.0

Early preview release for macOS and Linux ARM64, with Dart SDK 3.13.7 as the behavior reference.

- Add lexical captures to local and anonymous functions, including shared writes, `this`, recursion and per-iteration loop bindings.
- Support bound instance-method values, callable objects and implicit `call` extraction in supported function contexts.
- Support generic top-level and method calls with bounds, partial contextual inference and runtime type arguments, including type-changing recursion; add generic aliases and traditional function typedefs.
- Support switch expressions, if-case, object/List patterns, destructuring declarations and assignments, pattern loops and pattern switch statements with guards and shared case bodies.
- Support cascades, null-aware member/index chains and List conditional, loop, spread and null-aware elements.
- Add static members, named and const constructors, field initializer lists, generative redirection, explicit `new` and constructor aliases.
- Implement `List.insert`, `List.removeAt`, `List.sublist`, `StringBuffer.writeCharCode` and `StringBuffer.isNotEmpty`.
- Update the native runtime ABI from 11 to 14 for captured values, bound methods and heap type metadata. Use the compiler and runtime sources from the same release.
- Reject stale artifacts and incomplete validation evidence; bootstrap keeps the existing verified seed when rebuilding or validation fails.

Language implementation remains incomplete. Current behavior and remaining gaps are tracked in [specs/](specs/README.md).

## 0.2.0

Early preview release for macOS and Linux ARM64.

- Provide standalone native compiler archives with compatible runtime sources.
- Support simple classes, accessors, nullable/reified value checks, canonical const instances and lazy top-level initialization.
- Add noncapturing local and anonymous functions, structural function types and nongeneric type aliases.
- Resolve package configuration v2, language versions, file/package URIs, conditional imports and library parts.
- Include only the runtime components required by the program.

Captures, inheritance, general generics, exceptions, async code and most SDK libraries remain unsupported. Runtime sources and native compiler binaries from older releases must not be mixed with this version.

## 0.1.0

- Compile functions, control flow, strings, lists, and relative imports.
- Build a standalone native compiler that can compile its own Dart sources.
- Generate macOS and Linux ARM64 executables, including local Mach-O signatures in Dart.
- Export explicitly typed FFI callbacks as experimental macOS native libraries.

## 0.0.1

- Compile main and string-literal print calls to standalone macOS ARM64 executables.
