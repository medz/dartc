### ⚡ Speed

- **Small heaps have more room before a collection**, up to as much again as lives in 16 MB, not only in 4 MB. Building a program that serves HTTP takes 6% less of the processor, and a cache of 400,000 entries a fifth less time with a sixth more memory.
- **A loop over `list.cast()` reads the list itself** and takes up to a third less time.
- **A test or a cast of a value of any class goes straight to its answer** for null, an int and a bool, and an int needs no second look at how it is kept. A loop over `list.cast()` takes a quarter to two fifths less time once more.
- **`for` over typed data reads by index.** A loop over a `Uint8List` or an `Int32List` takes a tenth of the time or less, one over a `Float64List` a quarter.
- **`String.fromCharCodes` takes a `Uint16List` as a block**, in a twentieth of the time or less for text beyond Latin-1.
- **Loops read before they start what no trip changes**, also where that stands behind the test of an index. Writing objects to a list by index takes a tenth of the time, and `for` over a list of numbers a quarter.
- **Small numbers become text in a third less time**, `BytesBuilder` takes half the time for short parts, and a loop that writes to a `Uint8ClampedList` a fifth or less.
- **A remainder of a number that cannot be negative needs no correction.** `modPow` with a modulus up to 2^31 takes a third of the time.
- **A program leaves out what only a null would lead to, or only a value, where a field never holds one.** dartc follows what the whole program writes to each field that can be null. A program with `HttpClient` is 5% smaller and holds nothing of a TLS server, `sass` is 2% and `dart_style` 1% smaller, and most programs build in less time.
- **`Isolate.run` and `Isolate.exit` hand over large lists of bytes without copying them on Linux.** 16 MB arrive in 1.3 milliseconds instead of 14. A program that uses isolates gets 1.7 KB larger.
- **`List.filled(n, null)` uses the nulls already in storage.** A large list can leave pages untouched until the program reads or writes them.
- **String searches compare short strings in one word.** For longer strings they test both ends before walking the middle.

### 🐛 Fixes

- **`File` reads all of a file of `/proc/sys`.** Linux tells that these have no bytes, and `readAsString`, `readAsBytes` and `readAsLines` stopped after the first one.
- **`BytesBuilder(copy: false)` counts what it keeps** of a list that changes its length while it is read. Bytes that nothing had written could follow.
- **`String.split` keeps the empty field after a nonempty match at the end**, even if an empty match follows. For example, `'xx'.split(RegExp('x*'))` gives two empty strings.
