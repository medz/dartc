### 🐛 Fixes

- **`Dart_NewConcurrentNativePort` runs as many handlers at once as it is asked for.** It handled one message after the other whatever the limit, so a handler that waited held up all others ([#1028](https://github.com/medz/dartc/issues/1028)).
