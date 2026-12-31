### 🐛 Fixes

- **`noSuchMethod` answers calls through functions and other types, too.** With `final eat = fake.eat;`, where `Fake implements Cat` and only has `noSuchMethod`, `eat('')` ended the build or the program. A parameter that has no default value where it is promised is `null` in the `Invocation`, and functions and records have `noSuchMethod` themselves.
- **A factory that redirects takes the default values of its target.** `factory Area.other({int width}) = Area;` gave 0 or `null` for a missing `width`, and one in a deferred library ran before that was loaded.
- **`await` on a value of `T extends Object` waits if it is a future of that type only.**
- **An object with a generic method `call` can stand for a function**, as in `texts.map(same)`.
- **Names without a class can have selectors behind them**: `const .of(1).field` and `.origin!.next()!` were refused.
- **A mixin gets the type arguments that its superclass tells and the bounds of the others.** `class A extends Of<int> with Pair` was refused if `Pair<A, B extends String>` is `on Of<A>`.
- **More legal code builds**: named parameters such as `this._$`, `return;` in a generator without a written type, private abstract getters after a test for null, a type parameter that extends `Never` in a super-bounded type, constants that take types from around them, and `loadLibrary` of a deferred import whose library has a function of that name. `X extends FutureOr<X>` no longer exhausts the stack of the compiler.
- **More mistakes are found.** These built before: a default value such as `[]` without `const`, a generic function where its bounds do not allow the wanted type, `break` with the label of a `case`, an assignment to a variable of a pattern in its own `when`, and a mixin that makes a class implement both `Of<int>` and `Of<dynamic>`.
