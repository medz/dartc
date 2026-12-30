### 🐛 Fixes

- **A function read through a wider type argument is tested before it goes on.** With `class Box<T>(final int Function(T) read)` and a `Box<int>` seen as `Box<num>`, `pass(box.read)` handed on a function that takes only `int` as an `int Function(num)`. A call with `2.5` then gave 0, or ran another function. It throws a `TypeError` now, as `int Function(num) read = box.read;` did. `box.read(3)` still works.
