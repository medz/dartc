### 🐛 Fixes

- **An extension type in a type argument of a supertype is its representation at run time**, as everywhere else. With `class WrapMaker implements Maker<Wrap>`, a type test for `Maker<Wrap>` was false, a cast threw, and a generic function that takes a `Maker<T>` read 0 or null from the object, with no error. A `switch` over a sealed class also accepted cases that leave out such a class ([#1154](https://github.com/medz/dartc/issues/1154)).
