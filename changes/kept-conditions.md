### 🐛 Fixes

- **A condition that a `bool` variable keeps also tells which variables it assigned.** After `final found = words.isNotEmpty && (word = words.first) != '';`, the branch `if (found)` can read `word`. ([#1034](https://github.com/medz/dartc/issues/1034))
- **`identical(x, null)` promotes `x` as `x == null` does.** ([#1035](https://github.com/medz/dartc/issues/1035))
- **A condition about a private field no longer holds for another object.** After `final isSet = box._text != null; box = other;`, the branch `if (isSet)` took `box._text` for a `String`, and the program could crash.
