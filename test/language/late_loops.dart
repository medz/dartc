// Each read of a late variable can be the first, so all of them have code for
// its initializer.

import 'dart:ffi' show Finalizable;

class Lease(final int id) implements Finalizable;

List<int> values(List<int Function()> functions) => [
  for (final function in functions) function(),
];

void functions({required bool isFirst}) {
  late final each = [for (var i = 0; i < 3; i++) () => i];
  if (isFirst) {
    print(values(each));
  } else {
    print(values(each));
  }
}

void nested() {
  late final each = [for (var i = 1; i < 3; ++i) () => i];
  late final sums = [
    for (var i = 0; i < each.length; i++) () => i * 10 + each[i](),
  ];
  if (each.length > 2) print(sums.length);
  print(values(sums));
  print(values(sums));
}

void main() {
  late final squares = [for (int i = 0; i < 3; ++i) i * i];
  print(squares);
  print(squares);
  functions(isFirst: true);
  functions(isFirst: false);
  nested();
  late final lease = switch (Lease(7)) {
    final lease => lease.id,
  };
  if (squares.length > 3) print(lease + 1);
  print(lease);
  print(lease);
}
