import 'dart:ffi';

import 'package:dartc/interop.dart';

sealed class Kind<T>() {
  bool takes(Object? value) => value is T;
}

final class A<T>() extends Kind<List<T>>;

final class B<T>() extends Kind<Set<T>>;

final class C<T>() extends Kind<T?>;

final class D<T>() extends Kind<Map<T, T>>;

final class E<T>() extends Kind<(T, T)>;

final class F<T>() extends Kind<T Function()>;

final class G<T>() extends Kind<Iterable<T>>;

final class H<T>() extends Kind<Future<T>>;

final class I<T>() extends Kind<Map<int, T>>;

final class J<T>() extends Kind<List<T?>>;

/// Prints the types of objects whose classes are too many to compare, so a
/// table has them, and says how many of them take [value].
int _show<T>(T value) {
  final kinds = <Kind<Object?>>[
    ...[A<T>(), B<T>(), C<T>(), D<T>(), E<T>()],
    ...[F<T>(), G<T>(), H<T>(), I<T>(), J<T>()],
  ];
  print(kinds.map((k) => k.runtimeType).join(' '));
  return kinds
      .where((k) => k.takes([value]) || k.takes(value) || k.takes({0: value}))
      .length;
}

@Export<Int64 Function(Int64)>()
int show(int which) =>
    which == 0 ? _show(Duration.zero) : _show(StringBuffer('x'));
