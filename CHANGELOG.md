## [0.9.7](https://github.com/medz/dartc/compare/v0.9.6...v0.9.7) — 2027-01-02

Fixes crashes and wrong values with generic extension types, streams that never ended, and legal code that did not build.

### 🐛 Fixes

- **A generic extension type reads the objects that it wraps correctly.** A member of one could take an object with narrower type arguments, such as a `List<int>` in a `Table<Object>`, for one that holds its values in another way, which gave wrong values or crashed the program ([#1136](https://github.com/medz/dartc/pull/1136)).
- **A call of a function field checks its arguments where `this` has a wider type.** With a `Keeper<Cat>` and a `Keeper<Dog>` in one program, `final Keeper<Object?> self = this; self.feed(cat)` gave a cat to a function that only takes dogs. It throws a `TypeError` now ([#1141](https://github.com/medz/dartc/pull/1141)).
- **Waiting for the end of a stream works from any zone.** `close()` and `done` of a `StreamController`, and canceling a stream, never completed in a zone that runs no microtasks, such as the clock of a widget test. The zone that sends an event now decides when it is delivered, not that of the listener ([#1132](https://github.com/medz/dartc/issues/1132)).
- **A stream can be closed while it is canceled.** Canceling never completed if `onCancel` of a `StreamController` returned its `close()` ([#1133](https://github.com/medz/dartc/pull/1133)).
- **A canceled listener gets no more events.** If `onCancel` returned a future, an error or the end of the stream could still be delivered ([#1142](https://github.com/medz/dartc/pull/1142)).
- **Canceling during `addStream` runs `onCancel` after the added stream has ended.** It ran before that, and an error that it threw was also reported as uncaught ([#1142](https://github.com/medz/dartc/pull/1142)).
- **A class that only shares the name of a method no longer stops the build.** A call such as `pattern.allMatches(text, 0)` failed with "an operation on values of several types" or crashed the compiler if another class had an `allMatches` that cannot take it ([#1124](https://github.com/medz/dartc/issues/1124)). Found and fixed by [@kartikey321](https://github.com/kartikey321).
- **A cast can be compared with `<`.** `x as int < 0` failed with `expected a type` ([#1123](https://github.com/medz/dartc/issues/1123)).
- **An extension can have members named `hash`, `hashAll` and `hashAllUnordered`.** They were refused as members of every object ([#1127](https://github.com/medz/dartc/issues/1127)).

## [0.9.6](https://github.com/medz/dartc/compare/v0.9.5...v0.9.6) — 2027-01-01

Fixes crashes and wrong results, many of them found by running the language tests of the Dart SDK. `kill` ends busy isolates again, and more code of Dart builds.

### 🐛 Fixes

Isolates and C:

- **`kill(priority: Isolate.immediate)` ends an isolate that is busy**, such as one in `while (true) {}`, as it did up to 0.7.0. Only programs that ask for this priority pay for it: some of their loops take up to a third longer ([#1057](https://github.com/medz/dartc/issues/1057)).
- **Nothing more happens in an isolate after `kill` once the current event is over.** Timers that were already due still ran ([#1056](https://github.com/medz/dartc/issues/1056)).
- **A program whose main isolate is ended by `kill` or `Isolate.exit` fails.** It writes what ended it to standard error and ends with 255, where it ended with 0 unless it had set `exitCode` ([#1066](https://github.com/medz/dartc/issues/1066)).
- **`Isolate.exit` and `Isolate.current.kill` in a library no longer end the process of its host.** They end the Dart code of the library: the call returns to C, and later calls return zero without running ([#1032](https://github.com/medz/dartc/issues/1032)).
- **An isolate that opened a file and closed it leaves nothing behind when it ends.** It kept 4 KB for the rest of the program ([#1037](https://github.com/medz/dartc/pull/1037)).
- **Isolates of a Linux program can call C through `@Native`.** If the program opened no library itself, calls such as `malloc` could corrupt memory ([#1029](https://github.com/medz/dartc/pull/1029)).
- **A Linux program without a C library can read `NativeApi.initializeApiDLData`.** It crashed ([#1015](https://github.com/medz/dartc/issues/1015)).
- **`Dart_NewConcurrentNativePort` runs as many handlers at once as it is asked for.** It handled one message after the other, so a handler that waited held up all others ([#1028](https://github.com/medz/dartc/issues/1028)).
- **The function of `NativeCallable.listener` runs in the zone that made the listener.** It ran in the root zone, so `runZonedGuarded` missed its errors ([#1016](https://github.com/medz/dartc/issues/1016)).
- **External getters and setters can be for variables of C.** `@Native<Int>() external int get opterr;` crashed the compiler ([#1054](https://github.com/medz/dartc/issues/1054)).

Crashes, wrong results and missing checks:

- **A program of about 65,000 functions can catch exceptions.** It crashed at its first `throw` ([#1098](https://github.com/medz/dartc/pull/1098)).
- **A condition that a variable keeps no longer holds where it may be wrong.** After `final isSet = box._text != null; box = other;`, the branch `if (isSet)` took `box._text` for a `String`, and such programs could crash ([#1036](https://github.com/medz/dartc/pull/1036)).
- **A function read through a wider type argument is tested before it goes on.** With a `Box<int>` seen as `Box<num>`, a function that takes only `int` could be called with `2.5` and gave a wrong result. That throws a `TypeError` now ([#1043](https://github.com/medz/dartc/pull/1043)).
- **Inherited members and calls on `this` check their arguments** where an interface or a wider type makes that necessary. A `double` could be read as an `int`, or a `Holder<String>` take any object ([#1039](https://github.com/medz/dartc/pull/1039)).
- **Functions made in a loop that gives a late variable its value keep their own loop variables.** After `late final each = [for (var i = 0; i < 3; i++) () => i];`, all of them could give 3 ([#1042](https://github.com/medz/dartc/pull/1042)).
- **Elements of a dynamic value can be in a map or a set with those of others.** `{...unknown, ...texts}` took the types of `texts` and threw a `TypeError` for other values ([#1045](https://github.com/medz/dartc/pull/1045)).
- **`-0` in JSON is an integer**, so `jsonDecode('-0') as int` no longer throws. `-0.0` and `-0e0` are still doubles ([#1060](https://github.com/medz/dartc/pull/1060)).
- **`sin` and `cos` give the nearest `double` far more often**: 99.8% of the time instead of 97%. `cos(1.0)` was off in the last place, and tests of Flutter that compare rotations exactly failed ([#1058](https://github.com/medz/dartc/issues/1058)).
- **`noSuchMethod` answers calls through functions and other types, too.** With `final eat = fake.eat;`, where `Fake` only has `noSuchMethod`, `eat('')` ended the build or the program ([#1071](https://github.com/medz/dartc/pull/1071)).
- **A factory that redirects takes the default values of its target.** `factory Area.other({int width}) = Area;` gave 0 or `null` for a missing `width` ([#1071](https://github.com/medz/dartc/pull/1071)).
- **`await` on a value of `T extends Object` waits only if it is a future of that type** ([#1071](https://github.com/medz/dartc/pull/1071)).

Programs that did not build:

- **A program that allocates nothing can set `exitCode`.** `void main() { exitCode = 3; }` ended the build with `No symbol dartc:runtime.countCollections` ([#1089](https://github.com/medz/dartc/issues/1089)). Found and fixed by [@kartikey321](https://github.com/kartikey321).
- **Such a program can also take the `hashCode` of a constant object**, such as a value of an enum ([#1092](https://github.com/medz/dartc/pull/1092)).
- **A `bool` variable that keeps a condition also tells which variables it assigned, and `identical(x, null)` promotes `x` as `x == null` does** ([#1034](https://github.com/medz/dartc/issues/1034), [#1035](https://github.com/medz/dartc/issues/1035)).
- **An object with a method `call` can stand for a function if its class or the method is generic**, as in `final Function run = Runner<int>();` or `texts.map(same)`. A function whose type is a type variable takes all the arguments of that type ([#1040](https://github.com/medz/dartc/pull/1040), [#1071](https://github.com/medz/dartc/pull/1071)).
- **All members of a value of `T extends dynamic` can be used**, as in `value.size += 1`. Only calling a method built ([#1048](https://github.com/medz/dartc/issues/1048)).
- **A mixin class can be another name for `Object` with a mixin**, as in `mixin class Named = Object with Counts<int>;` ([#1041](https://github.com/medz/dartc/pull/1041)).
- **A class can inherit a member whose parameter is `covariant` in another of its interfaces**, also where a third one has another type for it ([#1039](https://github.com/medz/dartc/pull/1039)).
- **A package without a version in `package_graph.json` no longer stops the build** ([#1017](https://github.com/medz/dartc/issues/1017)).
- **A program without a heap can ask for a collection** with `collectNext` of `dart:dartc.collector` ([#1025](https://github.com/medz/dartc/issues/1025)).
- **A call of a static member that dartc does not support is reported at its position.** The compiler crashed instead ([#1047](https://github.com/medz/dartc/issues/1047)).
- **More legal code builds**: `const .of(1).field`, named parameters such as `this._$`, `return;` in a generator without a written type, constant constructors that use an operator or `length` of an extension, and mixins that get type arguments from their superclass ([#1071](https://github.com/medz/dartc/pull/1071)).

Mistakes that built before are errors now:

- **A type parameter bounded by `Object?` is not one without a bound.** With `T Function<T extends Object?>() make;`, `make().anything` was allowed ([#1084](https://github.com/medz/dartc/pull/1084)).
- **A member of a class hides a type or an import prefix of the same name in that class** ([#1084](https://github.com/medz/dartc/pull/1084)).
- **More mistakes are found**: a default value such as `[]` without `const`, a generic function where its bounds do not allow the wanted type, `break` with the label of a `case`, an assignment to a variable of a pattern in its own `when`, a class that implements both `Of<int>` and `Of<dynamic>` through a mixin, an object whose `call` is a field or a getter where a function is wanted, `const` for the variable of a `for`-`in` loop, and one file as a part of two libraries ([#1071](https://github.com/medz/dartc/pull/1071)).

## [0.9.5](https://github.com/medz/dartc/compare/v0.9.4...v0.9.5) — 2026-12-29

Fixes three wrong results that programs could get without an error, and builds more packages.

### 🐛 Fixes

- **A `switch` over the values of an enum takes no other object for one of them.** If a parameter got a value of an enum in one place and an object of a generic class in another, such an object could match `Color.red` ([#1013](https://github.com/medz/dartc/pull/1013)).
- **A method of a generic mixin used as a value equals itself again.** `List.remove` could miss a function that was added before, so a `removeListener` did nothing and memory grew without limit ([#1001](https://github.com/medz/dartc/issues/1001)). Found and fixed with [@kartikey321](https://github.com/kartikey321).
- **Generic code can make a `Pointer` whose type argument it does not know.** The program ended without an error where the result was used. The same went for each class with a type parameter that has a function type or a type of `dart:ffi` as its bound ([#994](https://github.com/medz/dartc/pull/994)).
- **Text written to a `StringSink` builds** if the sink is a `StringBuffer` in one place and an `IOSink` or a generic class in another. The compiler said that the operation is not supported yet, as on the official `pub` ([#1013](https://github.com/medz/dartc/pull/1013)).
- **A call through `dynamic` with type arguments builds** also if several classes inherit a method of that name that takes another number of them. The compiler ended with a `RangeError`, as on `jaspr_cli` ([#1011](https://github.com/medz/dartc/pull/1011)).
- **Constant constructors of more packages compile.** The initializers can use a generic function with a type parameter of the class, and read a parameter with `super.` whose default value is the one of the constructor above ([#979](https://github.com/medz/dartc/pull/979)).
- **`bool.fromEnvironment` and the like work without `const`** if their arguments are constants ([#979](https://github.com/medz/dartc/pull/979)).
- **A `switch` with a case for every value of an enum needs nothing behind it in files with a language version below 3.0**, as in `cli_completion` ([#982](https://github.com/medz/dartc/pull/982)).

## [0.9.4](https://github.com/medz/dartc/compare/v0.9.3...v0.9.4) — 2026-12-29

Fixes a crash of the compiler that 0.9.2 and 0.9.3 have. Version 0.9.1 does not have it.

### 🐛 Fixes

- **A comparison of `text[i]` within a `try` no longer stops the compiler** with a `TypeError` in `numberValues`. It did in 0.9.2 and 0.9.3 if the program also throws an object whose text reads a unit of another text ([#980](https://github.com/medz/dartc/issues/980)).

## [0.9.3](https://github.com/medz/dartc/compare/v0.9.2...v0.9.3) — 2026-12-28

Fixes calls of C with a `String` or another specific type as a `Handle` and `for` loops with a comma after the last update, neither of which compiled, gives functions their names in text again and prints the stack traces of uncaught errors. Vectors with the same bits are now equal, so a set merges them.

### ✨ New

- **A program from `dartc build` with `async` functions or `catch (error, trace)` prints the stack trace of an error that nothing catches.** It grows by some 100 to 250 bytes, and a failed cast or null check may still print only its text. Other programs stay the same to the byte ([#964](https://github.com/medz/dartc/pull/964)).

### ⚡ Speed

- **Reactive updates run faster.** In `alien_signals` on Apple silicon, this includes switching dependencies, batching writes and updating the visible rows of a scrolling list ([#922](https://github.com/medz/dartc/issues/922)).
- **The single comparison of a type test for a generic class now also covers subclasses** that inherit the same type arguments from a common base ([#922](https://github.com/medz/dartc/issues/922)).
- **Lists of objects are faster in programs that use HTTPS.** Sorting one by insertion takes a third less time, and a binary heap in one up to 45%. The programs are up to 1.9% smaller ([#955](https://github.com/medz/dartc/pull/955)).
- **Large downloads over HTTPS are faster.** `HttpClient` and `SecureSocket` copy most of what arrives once less, and 400 MB from the same machine arrive about 17% faster on Linux x64 ([#953](https://github.com/medz/dartc/pull/953)).
- **`Float32x4`, `Int32x4` and `Float64x2` in fields and variables take no memory of their own.** Writing one no longer allocates, and updating such a field takes 36% of the time it did ([#956](https://github.com/medz/dartc/pull/956)).
- **Small loops that make objects take less than half the time where the class of their list is not known.** That is measured with `list[i] = list[i] + other[i]` on a `List<Float32x4>` ([#958](https://github.com/medz/dartc/pull/958)).
- **Loops read a `Float32List` without calls and keep its numbers in single precision** on their way to another list or into a `Float32x4`. Making a `Float32x4` of four elements takes a third of the time it did, and `Float32x4.splat` of one a little over half ([#959](https://github.com/medz/dartc/pull/959)).
- **`signMask` of `Float32x4`, `Int32x4` and `Float64x2` takes one instruction on x64 and four or five on ARM64.** A comparison with its mask takes a third of the time it did on x64 ([#957](https://github.com/medz/dartc/pull/957)).
- **Maps and sets skip a second scan when `removeWhere` or `retainWhere` keeps every entry.** Filtering a map with shared keys rebuilds it at most once ([#926](https://github.com/medz/dartc/pull/926)).

### 🧠 Memory

- **Maps and sets take less memory, small ones most of all.** Each is 32 bytes smaller, and one with room for at most four keys that are objects, such as strings, needs no table beside them. The peak of `protoc_plugin` falls by 6% ([#962](https://github.com/medz/dartc/pull/962)).
- **Programs that end soon take less memory.** A heap gets its larger room only once the program has allocated 256 MB, so reading a CSV file takes 12 MB instead of 19 ([#954](https://github.com/medz/dartc/pull/954)).
- **Programs with a large heap ask Windows for about half as much memory.** They no longer reserve room for every object to wait for the garbage collector at once. The memory in use stays the same ([#961](https://github.com/medz/dartc/pull/961)).

### 🐛 Fixes

- **Two `Float32x4`, `Int32x4` or `Float64x2` values with the same bits are now equal and `identical`.** Each used to be an object of its own that only equaled itself. A set now keeps one of them, a map or an `Expando` takes them for one key, and `contains`, `indexOf` and `lastIndexOf` find one by its value. One with a NaN equals itself, while `0.0` and `-0.0` differ. A `WeakReference` to one is never cleared, and a `Finalizer` for one is never called. A program that has to tell equal ones apart can keep each in an object of its own class ([#956](https://github.com/medz/dartc/pull/956), [#967](https://github.com/medz/dartc/pull/967)).
- **A value of any type can be passed to C as a `Handle` and come back as one.** Since 0.8.0 a native function whose Dart signature said `String` or another type in place of `Object` did not compile, and a callback with such a parameter gave C `null` or crashed. A value of another type than the signature says throws a `TypeError` ([#963](https://github.com/medz/dartc/issues/963)).
- **A `for` loop can have a comma after its last update.** Version 0.8.6 took it, too, and `package:pdf` compiles again ([#930](https://github.com/medz/dartc/issues/930)).
- **The text of a function is its declaration**, such as `void top()`, `static void Pages.home()` or `int <closure>(String)`. Since 0.8.0 it was only `Closure`. A function that a program shows only inside an object whose type does not tell of it is `Function` alone ([#933](https://github.com/medz/dartc/issues/933), [#943](https://github.com/medz/dartc/issues/943)).
- **The text of a function type is written as in Dart.** `runtimeType`, errors of types and the text of a type say `int Function(String)` where they said `(String) => int` ([#943](https://github.com/medz/dartc/issues/943)).
- **`dartc run` and `dartc test` print the stack trace of an error that nothing catches**, also for an error of a future or a timer. The main isolate printed only the text of the error ([#960](https://github.com/medz/dartc/pull/960)).

## [0.9.2](https://github.com/medz/dartc/compare/v0.9.1...v0.9.2) — 2026-12-27

Fixes a `switch` on a `dynamic` value that did not compile and a null check in a pattern that gave a wrong result, both new since 0.8.6, and makes programs smaller and faster.

### ⚡ Speed

- **A type test for a generic class, such as `is Node`, is one comparison however many type arguments the program uses.** `package:alien_signals` executes 3% to 5% fewer instructions ([#922](https://github.com/medz/dartc/issues/922)).
- **Changing the order of bytes takes one instruction.** Code that turns four or eight bytes around with shifts and masks becomes the instruction of the processor for it, as does a rotation of 64 bits.
- **Short messages over TLS take a fifth less time to encrypt with AES-GCM.** The tag of one below 64 bytes takes one multiplication of four blocks fewer. The time is that of Linux x64.
- **A server signs with an RSA key in a sixth less time.** Squares of long numbers take three quarters of the products they took. A whole handshake takes 6% to 16% less.
- **Reading a top-level or static variable that holds a new object costs one load.** Where making the object only allocates and computes, it happens before `main`, and no read asks whether it has happened. Small functions also move into the `try` blocks that call them. The stack trace of an exception no longer names a small function that was inlined. `package:alien_signals` runs its ten workloads in 5% to 44% less time on x64 ([#922](https://github.com/medz/dartc/issues/922)).

### 📦 Size

- **Programs are up to 3% smaller.** Code that calls something anyway, or seldom runs, makes its objects with a call instead of in place. The `dart_style` command takes 2.3% less and `dartc` itself 2.7%.
- **Programs that use HTTPS are up to 34 KB smaller.** What the smallest one with an `HttpClient` has for it fell from 196 KB to 161 KB. The arithmetic for keys and signatures now has one form, which also checks the signatures of certificates.

### 🐛 Fixes

- **A switch expression on a `dynamic` value can cover it with `null` and `Object`.** This holds for `FutureOr<dynamic>` and for what is in lists and records, too. A type parameter `T` can be covered with `T _?` and `null` again ([#928](https://github.com/medz/dartc/issues/928)).
- **A null check on a type with null no longer counts as a case for null.** A case such as `dynamic v?` was taken for one that matches all values, and null then gave a wrong result instead of an error when compiling ([#928](https://github.com/medz/dartc/issues/928)).
- **`import '/a.dart'` in a package starts at the package's `lib` directory.** It was looked for at the root of the disk ([#928](https://github.com/medz/dartc/issues/928)).
- **The address of an IPv4 client on an IPv6 server is `::ffff:127.0.0.1`, no longer `::ffff:7f00:1`.** All addresses that a program did not write itself have this form, which RFC 5952 recommends ([#931](https://github.com/medz/dartc/issues/931)).

## [0.9.1](https://github.com/medz/dartc/compare/v0.9.0...v0.9.1) — 2026-12-26

Loops over typed lists run faster, programs that use `HttpClient` get smaller, and Linux isolates can hand off large byte lists without copying them.

### ⚡ Speed

- **`for` over typed data reads by index.** A loop over a `Uint8List` or an `Int32List` takes a tenth of the time or less, one over a `Float64List` a quarter. ([#908](https://github.com/medz/dartc/pull/908))
- **A loop over `list.cast()` reads the list itself** and takes up to a third less time. Faster type tests and casts for null, integers and booleans cut another 25–40% on x64. ([#908](https://github.com/medz/dartc/pull/908), [#917](https://github.com/medz/dartc/pull/917))
- **`String.fromCharCodes` takes a `Uint16List` as a block**, in a twentieth of the time or less for text beyond Latin-1. ([#908](https://github.com/medz/dartc/pull/908))
- **dartc moves reads of unchanged values out of loops**, even when an index check guards the read. Writing objects to a list by index takes a tenth of the time, and `for` over a list of numbers a quarter. ([#899](https://github.com/medz/dartc/pull/899))
- **Small numbers become text in a third less time**, `BytesBuilder` takes half the time for short parts, and a loop that writes to a `Uint8ClampedList` a fifth or less. ([#899](https://github.com/medz/dartc/pull/899))
- **A remainder of a number that cannot be negative needs no correction.** `modPow` with a modulus up to 2^31 takes a third of the time. ([#899](https://github.com/medz/dartc/pull/899))
- **`Isolate.run` and `Isolate.exit` can hand over large lists of bytes without copying them on Linux.** 16 MB arrive in 1.3 milliseconds instead of 14. A program that uses isolates gets 1.7 KB larger. ([#896](https://github.com/medz/dartc/pull/896))
- **`List.filled(n, null)` uses the nulls already in storage.** A large list can leave pages untouched until the program reads or writes them. ([#907](https://github.com/medz/dartc/pull/907))
- **String searches compare short strings in one word.** For longer strings they test both ends before walking the middle. ([#907](https://github.com/medz/dartc/pull/907))
- **Small heaps have more room before a collection.** Heaps with up to 16 MiB of live objects, up from 4 MiB, get at least that much space again. Building an HTTP server takes 6% less CPU time, and a cache of 400,000 entries takes a fifth less time with a sixth more memory. ([#917](https://github.com/medz/dartc/pull/917))
- **The garbage collector marks objects faster.** It fetches the next cache line ahead of time and keeps more of the marking loop's data in registers. ([#903](https://github.com/medz/dartc/pull/903), [#912](https://github.com/medz/dartc/pull/912))
- **dartc spends less time recognizing AES-GCM and compressing function names.** Recognition takes 53 ms instead of 128, and counting pairs in function names when building `sass` takes 60 ms instead of 176. ([#901](https://github.com/medz/dartc/pull/901), [#902](https://github.com/medz/dartc/pull/902))

### 📦 Size

- **dartc omits unreachable code when a nullable field always or never holds null.** A program with `HttpClient` drops the TLS server code and gets 5% smaller, `sass` gets 2% smaller and `dart_style` 1% smaller. Most programs also build faster. ([#894](https://github.com/medz/dartc/pull/894))

### 🐛 Fixes

- **Type inference keeps known type arguments when resolving another parameter's bound.** This fixes calls that use a record after a type test. ([#898](https://github.com/medz/dartc/pull/898))
- **`File` reads the full contents of files under `/proc/sys`.** Linux reports a size of zero, so `readAsString`, `readAsBytes` and `readAsLines` could stop after the first byte. ([#906](https://github.com/medz/dartc/pull/906))
- **`BytesBuilder(copy: false)` counts the bytes it keeps** when a list changes length during a read. Its result could include unwritten bytes. ([#910](https://github.com/medz/dartc/pull/910))
- **`String.split` keeps the empty field after a nonempty match at the end**, even if an empty match follows. For example, `'xx'.split(RegExp('x*'))` gives two empty strings. ([#900](https://github.com/medz/dartc/pull/900))

## [0.9.0](https://github.com/medz/dartc/compare/v0.8.6...v0.9.0) — 2026-12-26

dartc reads programs with a front end of its own, so it builds them several times as fast, with far less memory, and is less than a third of its size. Programs bring their own TLS on every system.

| Linux x64, 4 processors | 0.8.6 | 0.9.0 |
| --- | ---: | ---: |
| Size of dartc | 19.8 MB | 5.8 MB |
| Building hello world | 0.37 s, 93 MB | 0.02 s, 15 MB |
| Building an HTTP server | 4.1 s, 209 MB | 0.62 s, 50 MB |
| That server | 383 KB | 227 KB |
| Building a program that formats code with `dart_style` | 22.1 s, 913 MB | 3.2 s, 138 MB |
| That program | 1.76 MB | 1.33 MB |

Times and peak memory are medians of five builds.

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
- **New lists of a few elements take about half the time**, also those that a literal fills and typed ones. Building a program with dartc runs 2% to 3% fewer instructions.
- **Copies and new lists of 1 KB or more take a fifth to a third less time on Linux ARM64**, where the source and the target do not start alike or memory is cleared.
- **`gzip` and `zlib` compress in up to a third less time**, at the highest level in up to two thirds less, and most results are a little smaller.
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

- **The end of an isolate no longer clears four bytes of other memory on Linux.** Its thread freed its stack, and the system then cleared a word where that had been, which another thread could already use for something else.
- `ProcessSignal.watch` gives an event for each time that a signal arrived, also when it arrives again before the program could look.
- **Programs that print or compare records of many shapes now compile even if they never read `runtimeType`.** dartc could stop with `An object has a class without members`. ([#852](https://github.com/medz/dartc/pull/852))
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

## [0.8.6](https://github.com/medz/dartc/compare/v0.8.5...v0.8.6) — 2026-12-25

Fixes of all versions of 0.8. The last two made programs that were built without a word go wrong: build them again.

### 🐛 Fixes

- **`Completer<void>().complete()` works beside other completers.** It threw a `TypeError` in a program that also has a `Completer<Object?>` or one without a type. ([#602](https://github.com/medz/dartc/pull/602))
- **Null is no longer a `FutureOr<int>`.** A null of the static type `FutureOr<int>?` passed a test or cast to `FutureOr<int>`, and so did others whose type argument excludes null. ([#602](https://github.com/medz/dartc/pull/602))
- **Operators on `dynamic` check their operand.** `|`, `&`, `^` and the shifts of an int, and `|`, `&` and `^` of a bool, throw a `TypeError` for an operand of another type. They computed with its address, or crashed for null or a bool. ([#603](https://github.com/medz/dartc/pull/603))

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
