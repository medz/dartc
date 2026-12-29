### 🐛 Fixes

- **A `switch` over the values of an enum takes no other object for one of them.** If a parameter got a value of an enum in one place and an object of a generic class in another, such an object could match `Color.red`.
- **Text written to a `StringSink` builds** if the sink is a `StringBuffer` in one place and an `IOSink` or a generic class in another. The compiler said that the operation is not supported yet, as on the official `pub`.
