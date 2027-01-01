### 🐛 Fixes

- **A call of a function field checks its arguments where `this` has a wider type.** In a generic class that a program made with two type arguments, `final Keeper<Object?> self = this; self.feed(cat)` gave a cat to a function that only takes dogs. It throws a `TypeError` now, as it did with one type argument.
