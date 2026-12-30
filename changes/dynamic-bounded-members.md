### 🐛 Fixes

- **A property of a value whose type variable is bounded by `dynamic` can be read and written.** In `int place<T extends dynamic>(T value) => value.index as int;`, and in a class with such a parameter, reading, writing or tearing off a property was refused with `not supported yet`, as were some indexes, for example where `T` is `int`, `bool`, a record or `Null` ([#1048](https://github.com/medz/dartc/issues/1048)).
