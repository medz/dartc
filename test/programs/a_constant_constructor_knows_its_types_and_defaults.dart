/// The type parameter in the initializer is known where a constant is made.
class Convert<T> {
  final T Function(Object?) convert;
  const Convert([T Function(Object?)? convert]) : convert = convert ?? _cast<T>;
  static T _cast<T>(Object? value) => value as T;
}

class A {
  final int? x;
  final String? s;
  const A([this.x = 5]) : s = 'unnamed';
  const A.named({this.x = 7, this.s = 'named'});
}

// Without an argument, a parameter with `super.` has the default value of the
// one above, also where the initializers read it.
// [Super parameters](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.17/super-parameters/feature-specification.md#L85-L88)
class B extends A {
  final int? y;
  const B([super.x]) : y = x;
}

class C extends B {
  final int? z;
  const C([super.x]) : z = x;
}

class Named extends A {
  final int? y;
  final String? t;
  const Named({super.s, super.x}) : y = x, t = s, super.named();
}

// Callers know a parameter that sets a private field without the underscore.
class Private {
  final int? _x;
  const Private({this._x = 8});
}

class OfPrivate extends Private {
  final int? y;
  const OfPrivate({super.x}) : y = x;
}

// A type that does not admit the value above has null.
class Wide {
  final Object? x;
  const Wide([this.x = 'above']);
}

class Narrow extends Wide {
  final int? y;
  const Narrow([int? super.x]) : y = x;
}

// A parameter that needs a value has none for the one below.
class Required extends A {
  const Required({required super.x}) : super.named();
}

class BelowRequired extends Required {
  final int? y;
  const BelowRequired({super.x}) : y = x;
}

extension type const E(int value) {}

class OfE {
  final E e;
  const OfE({this.e = const E(7)});
}

class BelowOfE extends OfE {
  final E? f;
  const BelowOfE({super.e}) : f = e;
}

mixin M {}

class Mixed extends A with M {
  const Mixed([super.x]);
}

class D extends Mixed {
  final int? y;
  const D([super.x]) : y = x;
}

void main() {
  print(const Convert<int>().convert(3) + 1);
  print(identical(const Convert<int>(), const Convert<int>()));
  print(Convert<String>().convert('text'));
  print([const B().y, const B(3).y, const B(null).y, B().y]);
  print([const C().z, const C().y, const C(4).x, C().z]);
  print([const Named().y, const Named().t, const Named(x: null).y, Named().t]);
  print([const OfPrivate().y, const OfPrivate()._x, OfPrivate().y]);
  print([const Narrow().y, const Narrow().x, Narrow().y, Narrow().x]);
  print([const BelowRequired().y, const BelowRequired().x]);
  print([BelowRequired().y, BelowRequired().x]);
  print([const BelowOfE().e, const BelowOfE().f, BelowOfE().e, BelowOfE().f]);
  print([const D().y, const D().x, const D(6).y, D().y]);
}
