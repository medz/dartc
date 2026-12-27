### ⚡ Speed

- **Maps and sets skip a second scan when `removeWhere` or `retainWhere` keeps every entry.** Filtering a map with shared keys rebuilds it at most once.
