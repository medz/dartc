### 🐛 Fixes

- **The function of `NativeCallable.listener` runs in the zone that made the listener.** It ran in the root zone, so `runZonedGuarded` missed its errors and zone values were absent ([#1016](https://github.com/medz/dartc/issues/1016)).
