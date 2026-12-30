### 🐛 Fixes

- **A condition that a `bool` variable keeps also tells which variables it assigned.** After `final found = words.isNotEmpty && (word = words.first) != '';`, the branch `if (found)` can read `word`. ([#1034](https://github.com/medz/dartc/issues/1034))
- **`identical(x, null)` promotes `x` as `x == null` does.** ([#1035](https://github.com/medz/dartc/issues/1035))
- **A condition that a variable keeps no longer holds where it may be wrong.** The branch `if (isSet)` took `box._text` for a `String` after `final isSet = box._text != null; box = other;`, and a variable for one that is not null where a closure can set `isSet`. Such programs could crash.
