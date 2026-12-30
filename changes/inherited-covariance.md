### 🐛 Fixes

- **A member that a class inherits checks its arguments where an interface of the class makes them covariant.** With `class Both extends Base implements Taker<int>`, a call through `Taker<num>` could give a `double` to `Base.add(int x)`, which read it as an `int`. It throws a `TypeError` now, and a function object of such a member has the type that says so.
- **A call on `this` through a wider type checks its arguments.** After `final Holder<Object?> x = this;`, a `Holder<String>` took any object from `x.hold(1)`.
- **A class can inherit a member whose parameter is `covariant` in another of its interfaces.** Such classes were refused where a third interface or a mixin has another type for the parameter.
