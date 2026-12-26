### ⚠️ Breaking changes

- **Programs use several threads by themselves.** `--threads=<number>` and `CompileOptions.threads` set the most threads and replace `--parallel` and `CompileOptions.parallel`; 1 turns it off. Only programs with independent work hold code for it, about 4 KB, and a pair of long sums takes 45% less time. ([#392](https://github.com/medz/dartc/issues/392))
- **`Future.value(value)` of a dynamic value is a `Future<Object>`**, as the language infers it, and not a `Future<dynamic>`. So it throws a `TypeError` for null, and members of its result need a cast. Write `Future<dynamic>.value(value)` for the old type. The same goes for each function with an argument of the type `FutureOr<T>?`.
- **`--emit` replaces `--kind`, and `--no-optimize` replaces `--no-simplify-mir`.** The options of `package:dartc/compiler.dart` have the names of the command line too: `optimize`, `define`, `enableAsserts` and `symbols` replace `simplifies`, `environment`, `checksAssertions` and `namesFunctions` of `CompileOptions`.
- **Secure connections no longer use the libraries of the system**, so settings of OpenSSL and of Schannel do not count. `SSL_CERT_FILE` and `SSL_CERT_DIR` still do on Linux. Private keys of P-521 and Ed25519 are refused, so use RSA, P-256 or P-384. `HttpClient` takes a response that tells no length as cut, unless the server says that it ends.

### 🌍 Platforms

- **Programs bring their own TLS on every system**, written in Dart, for clients and servers. It has had no outside audit. `https` and other secure connections now work on Android. Programs for Linux need no OpenSSL and stay statically linked, so that they run in an empty container. Servers on macOS now have TLS 1.3 and choose a protocol, every system tells the keys, and on Windows a client no longer shows its certificate to a server that it rejects. ([#554](https://github.com/medz/dartc/issues/554)) Keys are exchanged with X25519 and ML-KEM-768 together, if the other side can, so that nobody can read a recording once there are quantum computers. That takes about 0.2 ms more of the processor on each side of a connection. A large transfer takes more of the processor on Linux and Windows, since the code of the systems uses more of its instructions: with AES-128-GCM a client gets 1.3 to 1.4 GB each second on Linux, where it got 1.6 to 2.7, and 0.8 instead of 1.2 on Windows. On macOS it takes a third less of the processor than before.
- **`SecurityContext` reads keys and PKCS #12 the same way on every platform**, with code in Dart, also without OpenSSL. The code of a bundle must fit its password, and a file that is encrypted in an unknown way says so.
- **Windows programs import nothing of the C runtime.** `DynamicLibrary.process()` still finds its functions, and the runtime is loaded only when one is asked for.

### ✨ New

- **`dartc run app.dart` compiles and runs a program in one step**, with the arguments behind the source file, and ends with its exit code, also when Ctrl-C lets the program close its things first. **`dartc check app.dart` only reports the errors** of a program or a library. `dartc build` is what dartc does without a command.
- **`dartc test` compiles the tests of a package and runs them**, each file in a process of its own. The tests of several packages of a workspace become one program. They use `package:test` as they are.
- **`dartc run` and `dartc test` tell the program where its packages are**, so that `Isolate.packageConfig` and `Isolate.resolvePackageUri` find them.
- **`--diagnostics=json` prints errors for tools**, one object on each line. `--timings` prints how long each part of a build took, and `--version` the version. Each command has a help of its own.
- **dartc tells every problem at once and shows where it is**, not only the first one of each function. The line of the source is below each message, with a mark under the part that is wrong. Messages say what is expected and what was found, and paths are relative to the working directory. `SourceProblem` has the line and the length of that part as `text` and `length`.
- **A part can have imports, exports and parts of its own**, as the language has accepted it. The names of its own imports and of the files above it are in scope. The official tools do not read such parts yet.
- **An import or an export can name a library without quotes**, as the language has accepted it: `import dart/async;`, `import path;` for `package:path/path.dart`, and `import path/src/style;`. The official tools do not read that yet.

### ⚡ Speed

- **dartc reads and checks programs with a front end of its own**, not with `package:analyzer`. It builds itself in about half the time and with less than half the memory, `dart_style` in 16% less time and with 47% less memory, and is 3.3 MB smaller. ([#716](https://github.com/medz/dartc/pull/716))
- **dartc packs each function as soon as it is translated**, which takes a tenth of the room. Building `dart_style` takes 16% less memory and dartc itself 7% less.
- **Packages are checked for errors once.** Building `dart_style` takes 16% less time at first and 9% less afterwards, with a quarter less memory. What passed is recorded in the user's cache directory; `DARTC_CACHE` names another directory, or none if empty.
- **dartc optimizes and writes machine code on several processors.** On four of them, building `dart_style` takes 15% less time, dartc itself 22% less and a program that serves HTTP 16% less.
- **dartc does less work for each function.** Building `dart_style` runs 8% fewer instructions, and a small program 8% to 9% fewer. Functions without a loop skip all that is only for loops.
- **dartc gives back the memory that only reading a program takes** before it optimizes. Building `pana` takes 19% less memory and `dartdoc` 22% less.
- **dartc keeps less of what it finds out about types.** Building a large program such as `dartdoc` takes 8% less memory.
- **`Function.apply` calls by the number of arguments**, not with code for each function of the program. A program that uses `package:xml` builds in about half the time and with a quarter less memory.
- **Very large classes and functions build in time that grows with their size**, not with its square. A program of 8,000 small functions takes 2 seconds instead of 14, a class of 10,000 methods with a list that calls for each 5 instead of 35, a list of 20,000 texts half a second instead of 9, a function of 8,000 statements 1.8 seconds instead of 6.6, and a switch with 4,000 cases 1 second instead of 1.5.
- **New objects have a part of the heap for themselves**, in programs with at least 128 KB of code. What lives on moves out, so the rest takes no time to free. dartc builds itself in 22% less time and with 7% less memory, and `dart_style` in 20% less time. Reading a large document with `package:yaml` takes 59% less time, `dartdoc` 30% less and `protoc_plugin` 29% less, with 21% less memory.
- **Long list literals build in time and size that grow with their length**, not with its square. A program with a list of 2,000 new objects has 0.24 MB instead of 9.7 and builds in 0.4 seconds instead of 3.9, with 65 MB of memory instead of 1 GB.
- **A large heap uses large pages on Linux**, once it has 16 MB, and a collection waits less for memory. dartc builds itself in 7% less time, and a program with a cache of 4 million entries takes a fifth less.
- **The collector marks with several threads**, for heaps of 8 MB or more. On four processors, formatting a large file with dart_style takes 27% less time, and 18% less on Windows.
- **The collector looks only through the parts of a large old list that changed**, a kilobyte each, not the whole list. Building `dart_style` spends 22% less time in the collector.
- **`print` takes 65% less time for a line of ASCII**, and about a tenth less for one in Chinese. Programs that print are up to 0.8 KB smaller.
- **Messages to other isolates cost less.** One of 4,000 objects or of 1 KB of text takes a fifth less time to go and come in.
- **HTTP servers and clients send the last part of a message at once.** The kernel held a small one back for up to 40 ms. To post 64 KB and get them back takes 0.12 ms instead of 2.2 on average.
- **Loops over lists and sets with a function take less time**, such as `any`, `fold`, `firstWhere` and `forEach` of lists and `any` of sets: a third for sets, down to a tenth for typed data. Copies of lists take 15% to 35% less, those of a few elements between typed lists half, and on macOS ARM64 a third.
- **A loop over `list.indexed` reads the list itself** and takes less than half the time.
- **Lists find objects and texts without a call for each element.** `indexOf`, `contains` and `remove` of a list of objects take about half the time.
- **Loops read before they start what no trip changes**, also where that stands behind the test of an index. Writing objects to a list by index takes a tenth of the time, and `for` over a list of numbers a quarter.
- **Small numbers become text in a third less time**, `BytesBuilder` takes half the time for short parts, and a loop that writes to a `Uint8ClampedList` a fifth or less.
- **A remainder of a number that cannot be negative needs no correction.** `modPow` with a modulus up to 2^31 takes a third of the time.
- **New lists of a few elements take about half the time**, also those that a literal fills and typed ones. Building a program with dartc runs 2% to 3% fewer instructions.
- **Copies and new lists of 1 KB or more take a fifth to a third less time on Linux ARM64**, where the source and the target do not start alike or memory is cleared.
- **A program leaves out what only a null would lead to, or only a value, where a field never holds one.** dartc follows what the whole program writes to each field that can be null. A program with `HttpClient` is 5% smaller and holds nothing of a TLS server, `sass` is 2% and `dart_style` 1% smaller, and most programs build in less time.
- **`gzip` and `zlib` compress in up to a third less time**, at the highest level in up to two thirds less, and most results are a little smaller.
- **`Isolate.run` and `Isolate.exit` hand over large lists of bytes without copying them on Linux.** 16 MB arrive in 1.3 milliseconds instead of 14. A program that uses isolates gets 1.7 KB larger.
- **Isolates that answer each other no longer sleep in between.** A number goes and comes in 1.4 microseconds instead of 27, since a thread looks for the next message for a moment before it sleeps, less often where none comes. 16 MB take a third less time. ([#811](https://github.com/medz/dartc/pull/811))
- **Calls are cheaper.** Tail calls of function values and members jump, and more small functions, also ones that return several values, become part of their callers. Loops over a list wrapped in a class or extension type take up to half the time.
- **SHA-256 and ChaCha20 run far fewer instructions** through 32-bit arithmetic, rotates and better register use. SHA-256 of `package:crypto` runs 17% fewer for masked arithmetic and 12% fewer for rotates on x64.
- **AES and GHASH in plain Dart use the instructions of the processor for them**, in any package, from tables or bit by bit. AES-GCM of `package:tls` takes a thirtieth of the time, about 3,000 MB/s on x64, which is still several times less than OpenSSL. That of `package:cryptography` takes a third. On a processor without them, the code runs as it is written.
- **Loops over typed data take several elements at once.** Scaling a `Float32List` or shifting a `Uint32List` on x64 takes an eighth of the time or less.
- **Typed data is read and written without extra work.** Views hold the address of their first element, single accesses are no longer calls, and more index checks are left out.
- **Loops over a `List` of any class run faster.** Finding a number in a `List<int>` takes a fifth of the time, and `forEach` over numbers is now faster than with the official `dart`.
- **Comparing values of any class is faster.** `==` takes 15% to 40% less time where nothing tells their classes, and a lookup in a map or set with texts or objects as keys about a tenth less. `identical` of two objects takes less than half the time.
- **A function can end with the last operand of `&&` or `||`.** What a call gives there is no longer tested first, and the call needs no frame of its caller.
- **Copying a part of typed data takes up to a third less time**, with `sublist` or `fromList`, and encoding ASCII, Latin-1 or UTF-8 10% to 20% less. The new memory is not cleared before it is written.
- **A `switch` on texts or on an enum takes 40% less time.** A switch expression goes to its case by halving the constants, as a statement did already, and a text is only compared with the cases of its length.
- **Generators that go through others with `yield*` take a seventh of the time**, however deep they are nested, as a walk of a tree is.
- **The `name` and `toString` of an enum value take 60% less time**, and `is T` for a type such as `List<int>` a third less.
- **Number conversions and rounding are faster on x64.** `round` and `floor` of a double take 40% to 45% of the time.
- **A local function knows the class of a new list, set or map that it uses from outside**, such as `final all = <int>[]`. Adding to one goes straight to its code.
- **`int.parse` and `int.tryParse` read decimal digits faster**, including when the radix is given as 10. They check the width of the text once for up to 18 digits.
- **Faster core methods:** `String.fromCharCodes` (a twentieth of the time), `base64.decode` (a fifth), `int.parse` (half) and division by a number in loops (half).
- **Sets are cleared at once.** Walking a large document of `package:yaml`, which makes a small set for each lookup, takes a quarter less time. ([#609](https://github.com/medz/dartc/pull/609))
- **`Int32x4` and other small objects stay in registers in large functions too**, and where a list of them is read through a view. ChaCha20 over four blocks at once takes 1.05 ns for each byte in programs where it took 2.8.
- **A product of 128 bits takes one instruction**, in any package that works out its upper 64 bits from the halves of the factors, as hash functions, random numbers and arithmetic with large numbers do. `package:xxh3` takes a third less time for 128 bytes. [What the compiler finds](https://github.com/medz/dartc/blob/main/ARCHITECTURE.md#arithmetic-with-an-instruction-of-its-own).
- **Words compare without signs in one instruction**, where a package turns both with the lowest number, as Dart has no operator for that. The carry of a sum is then added at once, and a condition that only chooses 1 or 0 needs no branch.
- **Less copying between registers.** The n-body benchmark runs 14% fewer instructions on x64.
- **Functions that many others call run the small functions that they need without a call.** Programs with many hash tables run up to 13% fewer instructions, `package:yaml` 10% fewer, `package:markdown` 3% fewer, and dartc 1.9% fewer to build a small program.
- **A comparison is made once.** In a program that has several ways to compare keys, tables with numbers as keys used all of them on each key, and a binary search asked twice which of its ends to move. dartc runs 0.7% fewer instructions to build a program.
- **Loops take the length of an array once.** A run of `package:markdown` executes 5% fewer instructions.
- **`contains`, `indexOf`, `indexWhere` and `every` of a usual list read it themselves.** dartc runs 1% fewer instructions to build a small program.
- **Whether an object is a usual list takes one comparison**, where it took up to five. Each for-in loop over a `List` and many methods ask it. dartc itself runs 1.9% fewer instructions and is 63 KB smaller.
- **The class of any value takes one instruction less to find**, and whether it is a number one comparison. dart_style takes 0.2% fewer bytes. Where a program keeps only the low 8, 16 or 32 bits of a field, it reads just those.
- **A shift under a mask of the bits that it moves is an unsigned one**, such as `x >> 7 & mask` where `mask` is `Int32x4.splat(0x1ffffff)`. ChaCha20 over four blocks at once, written like this, takes a sixth less time.
- **One check for several indices.** A loop that takes eight elements on each trip checks the last index only. SHA-256 runs 6% fewer instructions.
- **Loops check their indices before they start.** A loop such as `for (var i = 0; i < n; i++)` runs as far as its lists reach, and only a trip beyond that checks and throws. SHA-256 of `package:crypto` runs 8% fewer instructions, and a JPEG encoder and decoder 3% fewer.
- **The optimizer passes over what it cannot improve.** dartc runs 1% fewer instructions to build a program, and is 1% smaller.
- **Records reuse a constant `runtimeType` when dartc knows the types of their fields.** This also works for [nested records with reference fields](bench/mechanisms/record_types.md). Records stored in the same layout share code for comparison and hashing. ([#244](https://github.com/medz/dartc/issues/244))

### 📦 Size

- **dartc is much smaller:** 21% fewer bytes from its own data, 4% from analyzer checks it never reported and 4.5% from member tables, among others.
- **dartc holds no package of others any more.** It reads what build hooks write and what configures them in `pubspec.yaml` with code of its own, which takes 7% off its size. Anchors, aliases and tags below `hooks` in that file are an error that names the line.
- **Programs are smaller too.** Unused `dart:` classes leave the tables, printing lists and sets takes up to 4 KB less, and member tables are shared.
- **Generic classes ask less about types.** Their code knows that it runs only for objects of its own kind, so that of `HashTable<int>` no longer asks whether a table is a `HashTable<Never>`.
- **A type test such as `is Map` or `is List` compares fewer ranges of classes.** Maps lie next to each other, iterables too, and a class of which the program makes no object no longer counts. dart_style takes 6 KB less with both.
- **Objects keep fewer types for tests such as `is T`.** The compiler knows which classes have each type, so only a class with type arguments, its own or those of a supertype, needs a type of its own there. The types that stay take less room. dartc and dart_style are 1.3% smaller, and a program of 57 KB with generic code is 8% smaller and compiles with 7% fewer instructions.
- **The code that makes objects and lists is shorter.** The compiler counts the bytes of a list whose length it knows, and a full block of memory takes one instruction less at each place that makes an object. On x64 the code for that is near, so that the jumps to it are short, and its small constants take two bytes less. dartc is 3.3% smaller and dart_style 1.6%.
- **Programs copy bytes with one routine**, not a second one for ranges that overlap. Most programs with lists and strings are 260 to 510 bytes smaller on Linux and Windows.
- **Reads of memory whose value nothing uses are left out**, which takes up to 0.2% off a program.
- **The frame tables of the collector take less room**, so programs take up to 0.2% fewer bytes. What a throw looks up is smaller too: 3 KB less for dart_style.
- **The names in stack traces take about half the room.** dart_style is 2.2% smaller, and dartc itself 1%.
- **Making an object stays a call where the code in its place would take more room.** dartc is 2.3% smaller, dart_style 0.8%.
- **Date code no longer carries a regular expression engine**, over 100 KB of about 141 KB, and Windows programs that use files or directories lose it too. UTC-only programs also drop time zones, another 10 KB.
- **HTTP clients, web sockets and cookies lose that engine as well**, as does `Process` on Windows. Each program is about 100 KB smaller. ([#656](https://github.com/medz/dartc/pull/656))
- **Programs with isolates no longer hold a way to call each function** that takes one argument. Only those that give a `RawReceivePort` a handler do. ([#597](https://github.com/medz/dartc/pull/597))
- What a program does only where `Platform.isMacOS`, `Platform.isWindows` or another of these is true is no longer in the programs for other systems. A Linux program that runs an isolate only on macOS takes 648 bytes, where it took 92 KB.

### 🧠 Memory

- **Memory goes back to the system after a peak.** A program that stayed at 366 MB after building four million objects once now goes down to 47 MB.
- **Building large programs takes less memory.** `pana` and `dartdoc` build with 7% less at the peak, because dartc keeps less of what it knows about each function until all are translated.
- **Generic objects share their run-time types.** A program with 200,000 small ones takes half the memory and a third of the time.
- **A regular expression releases its input after each search.** A match still keeps its own input and captures.

### 🐛 Fixes

- **`BytesBuilder(copy: false)` counts what it keeps** of a list that changes its length while it is read. Bytes that nothing had written could follow.
- **The end of an isolate no longer clears four bytes of other memory on Linux.** Its thread freed its stack, and the system then cleared a word where that had been, which another thread could already use for something else.
- `ProcessSignal.watch` gives an event for each time that a signal arrived, also when it arrives again before the program could look.
- **Programs that print or compare records of many shapes now compile even if they never read `runtimeType`.** dartc could stop with `An object has a class without members`. ([#852](https://github.com/medz/dartc/pull/852))
- **`String.split` keeps the empty field after a nonempty match at the end**, even if an empty match follows. For example, `'xx'.split(RegExp('x*'))` gives two empty strings.
- **A shuffle of `Int32x4` or `Float32x4` on ARM64 no longer changes another vector.** Where the lanes had no instruction of their own and one operand was used for the last time, it wrote over whatever was in the register V29. That took a function with about thirty vectors in use at once. ([#817](https://github.com/medz/dartc/pull/817))
- **A symbol of several names, such as `#_a.b`, is the same one in every library**, and identical to `const Symbol('_a.b')`. It stands for the name of a library, which is never private.
- **`?.` and `?..` skip nothing behind a test that showed that the target is not null**, so a variable that is set there has its value afterwards.
- **An error in a constant constructor is told once**, there, and not at each constant that it makes too.
- **A `late` variable that an assertion gives its value can be read behind it**, and one that an assertion sets to null is null there.
- **An extension applies only where the type arguments fit its bounds.** `extension on (T, T)` with a bound on `T` no longer counts for a value whose `T` would be outside of it.
- **The type arguments that dartc infers from a type parameter after a test are the type parameter itself.** After `if (x is int)`, `[x]` is a `List<X>`, and not a list of a type that no program can write.
- **Packages such as `sass` and `protobuf` build.** Three things that dartc refused are right: `case <= 0x1f` behind a `case null`, a super parameter of a primary constructor whose body calls a named constructor, and `list ??= value` where a list is needed and `value` is dynamic.
- **A pattern takes the method `call` of an object where it needs a function**, as in `var (int Function(int) f) = Adder();`, and a generic function as a constant in a pattern gets its type arguments. Both ended with a `TypeError` or did not match.
- **More programs build that dartc refused or stopped at.** A constant can name itself in a branch that is not taken, `const a = Name('a') + 'b'` works in a function for an extension type `Name`, a `dynamic` variable stays one after it was assigned, and so do members called with arguments on a `FutureOr`.
- **A constant can be a constructor of an extension type**, as in `const id = UserId.new`. dartc ended with an exception.
- **Late fields of a mixin work in every class that applies it.** They were read and written at the place that the first of these classes has for them, which crashed the program or changed other fields. All releases since 0.8.0 have this error. ([#689](https://github.com/medz/dartc/pull/689))
- **A method of a generic mixin is the right one when it is read as a function.** `store.clear` ran the method of another class if a value of the type of `store` could have the one of a mixin with a type argument such as `String`. This affected `clear` of an `UnmodifiableMapView` that is known as a `Map`.
- **A method of an object can be compared with an int**, as in `for (final Object? x in values) x == list.add`. The program crashed where the int was small.
- **A type without its type arguments is an error where no type arguments fit**, also if an alias hides that. With `typedef Both<T> = T Function(T)`, the class `A<T extends Both<A<T>>>` needs them written. Such an enum is an error, as is, before version 2.14 of the language, a function type with type parameters as a type argument or a bound.
- **`Platform.environment.containsKey` ignores case on Windows,** as `[]` of that map does, and so does `contains` of its `keys`.
- **A Dart function that C calls as several types gets its arguments right in each.** `Pointer.fromFunction` of one function as `Int64 Function(Int8)` and as `Int64 Function(Int64)` gave the same code for both, which read every argument as an `Int8`.
- **Extension members work on values that can only be null**, such as `firstOrNull` of an `Iterable<Never>`. Each use threw a `NoSuchMethodError`. ([#611](https://github.com/medz/dartc/issues/611))
- **Functions can return a null-aware call on a `Null`**, such as `() => none?.close()`. dartc refused them. ([#612](https://github.com/medz/dartc/issues/612))
- **Closures in static methods and factory constructors can write fields** of an object of the same class, such as `(value) => counter.count = value`. dartc refused them. ([#643](https://github.com/medz/dartc/pull/643))
- **Programs that copy a list and allocate nothing build again.** ([#610](https://github.com/medz/dartc/issues/610))
- **An error of `onCancel` reaches who cancels, or else the zone.** It was lost where nobody waited for the cancel, as in `asFuture`, and `addStream` reported it as its own. ([#624](https://github.com/medz/dartc/issues/624), [#625](https://github.com/medz/dartc/issues/625))
- **Zones run the callbacks that they are given.** Those of `scheduleMicrotask`, `createTimer` and `createPeriodicTimer` go through `run` or `runUnary`, once, and their errors to the handler of the zone. ([#623](https://github.com/medz/dartc/issues/623))
- **`Future.onError` takes each result of the static type**, such as a double for a `Future<num>` that is a `Future<int>`. ([#638](https://github.com/medz/dartc/issues/638))
- **An error whose `toString` throws ends only its isolate**, not the process. `SendPort.send` takes an `Isolate`. ([#618](https://github.com/medz/dartc/issues/618), [#619](https://github.com/medz/dartc/issues/619))
- **Messages to an isolate that has ended are ignored, also if a later one has its place.** Such a message could end the program with a fault where the later isolate had fewer ports.
- **`Isolate.ping` and `addOnExitListener` refuse a response that is no simple value**, as they document, such as an object of a class of the program. They sent it.
- **`List.copyRange` asks of each element whether the target can hold it**, not of the list. ([#629](https://github.com/medz/dartc/issues/629))
- **Views follow what they show.** `elementAt` and `last` of a cast set or queue cast one element, the keys of `asMap()` follow the list, and an iterator over the values or entries of a `SplayTreeMap` keeps its `current`. ([#630](https://github.com/medz/dartc/issues/630), [#631](https://github.com/medz/dartc/issues/631), [#632](https://github.com/medz/dartc/issues/632))
- **`RegExp` has two more groups of ECMAScript:** `(?i:a)` changes flags for a part of a pattern, and groups in different alternatives can share a name. A Unicode pattern that starts between the two units of a character starts with that character. ([#633](https://github.com/medz/dartc/issues/633), [#634](https://github.com/medz/dartc/issues/634))
- **URIs without a host keep their first slash:** `s:a/..` is `s:/`. `host` keeps the brackets of an address of a version after 6, and the default port as an argument is the same as none. `origin` throws a `StateError` for one without a host. ([#635](https://github.com/medz/dartc/issues/635), [#636](https://github.com/medz/dartc/issues/636), [#637](https://github.com/medz/dartc/issues/637), [#690](https://github.com/medz/dartc/issues/690))
- **Errors name files of the standard library in their package**, such as `package:dartc_libraries/core/int.dart`, not below a `/dartc` directory that does not exist. ([#598](https://github.com/medz/dartc/pull/598))
- **`remainder` and `clamp` on numbers have `int` or `double` types**, so `y ^ (y - x.remainder(7))` compiles.
- **`RawDatagramSocket.bind` takes an IPv6 address on Windows**, where it failed for each of them with error 10022.
- **`dart pub global activate` now explains itself:** `dartc` says this way of installing does not work and names the ways that do. ([#518](https://github.com/medz/dartc/pull/518))
- **Pipes and large files no longer stop a program** that uses the methods of `File` and `RandomAccessFile` that return a future. One that wrote a pipe with a name and then read it waited for ever, and to read 200 MB held up timers and connections for 80 ms, now 2 ms at a time. On Linux `flush` waits for the device in parts too, about 13 ms at a time after 200 MB instead of 100. ([#617](https://github.com/medz/dartc/issues/617), [#648](https://github.com/medz/dartc/issues/648))
- **On macOS, what a program reads from a pipe with a name ends** when the last writer leaves, the standard input too. A program started with `< pipe` never saw the end of it.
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
- **Servers with `shared: true` take every connection to an IPv6 address on Linux.** Without `v6Only`, about half of them waited for ever while one of the servers had no listener. ([#720](https://github.com/medz/dartc/issues/720))
- **`NetworkInterface.list` gives IPv6 addresses that equal the same address written out** on Linux, such as `InternetAddress.loopbackIPv6`. Only link-local ones belong to one interface.
- **`Socket.connect` with a `sourcePort` reaches IPv6 addresses.** It took a source of IPv4 for each. ([#701](https://github.com/medz/dartc/issues/701))
- **`HttpClient` no longer repeats a request without end** if a server asks for a digest that it cannot make, such as SHA-256, and there are credentials for the place. It sent tens of thousands of requests in a second. It now takes another challenge of the server, or gives the answer with status 401.
- **`HttpClient` uses the `nextnonce` of a server**, which saves one request for each nonce, and counts on when the same credentials are added again.
- **`HttpHeaders.noFolding` also holds for a header that is added later.**
- **`HttpClient` counts the requests of digest authentication for each nonce** if several start together. Two of them had the same count, which a strict server takes for a replay. ([#706](https://github.com/medz/dartc/issues/706))
- **`InternetAddress.lookup` fails for a name that ends in a number**, such as `127.1` or `0177.0.0.1`. It asked a name server, which can answer with another address than other programs take it for. ([#702](https://github.com/medz/dartc/issues/702))
- **`Process` finds a program in the `PATH` of its `environment` argument** on Linux. It looked at that of the calling program. ([#661](https://github.com/medz/dartc/issues/661))
- **`Socket.remoteAddress` throws once the socket is closed**, `InterfaceAddress.broadcast` is null for IPv6 alone, a class that extends `FileSystemEntity` inherits `delete`, and `HttpClient` throws an `HttpException` for a proxy configuration that names nothing. ([#627](https://github.com/medz/dartc/issues/627), [#628](https://github.com/medz/dartc/issues/628), [#626](https://github.com/medz/dartc/issues/626), [#616](https://github.com/medz/dartc/issues/616))

### 🚧 Known issues

- **A client `SecureSocket` on macOS** that is neither read to its end nor destroyed keeps the program running. [What this means](https://github.com/medz/dartc/blob/main/README.md#know-what-to-expect).
