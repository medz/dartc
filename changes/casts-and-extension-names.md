### 🐛 Fixes

- **A cast can be compared with `<`.** `x as int < 0` failed with `expected a type`, since the `<` was read as the start of type arguments ([#1123](https://github.com/medz/dartc/issues/1123)).
- **An extension can have members named `hash`, `hashAll` and `hashAllUnordered`.** They were refused as members of every object, though `Object` only has static methods of these names ([#1127](https://github.com/medz/dartc/issues/1127)).
