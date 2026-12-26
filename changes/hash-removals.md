### ⚡ Speed

- **Maps and sets skip a second scan when `removeWhere` or `retainWhere` keeps every entry.** Filtering a map with shared keys rebuilds it at most once. The `alien_signals` todo list used 20% less peak memory on Linux x64 ([#922](https://github.com/medz/dartc/issues/922)).
