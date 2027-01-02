### 🐛 Fixes

- **A struct with a field of a `sealed` or `abstract` struct or union builds.** The compiler could end with a `TypeError` when something looked at the class of such a field's value, as `is` and `runtimeType` do.
