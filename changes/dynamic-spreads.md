### 🐛 Fixes

- **Elements of a dynamic value can be in a map or a set with those of others.** `{...unknown, ...texts}`, where `unknown` is dynamic and `texts` a `Map<int, String>`, was a `Map<int, String>` and threw a `TypeError` for other values. It is a `Map<dynamic, dynamic>` now.
