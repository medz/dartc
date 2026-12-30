### 🐛 Fixes

- **`-0` in JSON is an integer.** `jsonDecode('-0')` gave the double `-0.0`, so that `jsonDecode('-0') as int` threw a `TypeError`. It gives `0` now, like every number without a point or an exponent. `-0.0` and `-0e0` are still doubles.
