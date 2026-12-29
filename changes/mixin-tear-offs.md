### 🐛 Fixes

- **A method of a generic mixin used as a value equals itself again.** `List.remove` could miss a function that was added before, so a `removeListener` did nothing and memory grew without limit. [#1001](https://github.com/medz/dartc/issues/1001) Found and fixed with [@kartikey321](https://github.com/kartikey321).
