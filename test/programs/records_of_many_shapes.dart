/// Records of many shapes, of which nothing but the object tells the kind.
/// [Record members](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L705-L771)
library;

@pragma('vm:never-inline')
Object? general(Object? value) => value;

(T, U) pair<T, U>(T a, U b) => (a, b);

/// Each is equal to none of the others.
final values = <Object?>[
  general(()),
  general((1,)),
  general((1.5,)),
  general((null,)),
  general((1, 2)),
  general((1, 2.5)),
  general((1.5, 'b')),
  general((a: 1)),
  general((a: 'x')),
  general((b: 1)),
  general((1, a: 2)),
  general((a: 1, b: 2)),
  general((1, 2, 3)),
  general((1, true, 'c', 2.5)),
  general((1, (2, 3), c: (a: 4))),
  general((1, (2, 4), c: (a: 4))),
  general((1.5, 2.5, 3.5, z: null, y: false)),
  general(0),
  general('(1, 2)'),
  general(null),
];

/// The same records from other static types, in other boxes where they differ.
final again = <Object?>[
  general(()),
  general((_any(1),)),
  general((_any(1.5),)),
  general((_any(null),)),
  general(pair<Object, Object>(1, 2)),
  general(pair<num, num>(1, 2.5)),
  general(pair<Object?, Object?>(1.5, 'b')),
  general((a: _any(1))),
  general((a: _any('x'))),
  general((b: _any(1))),
  general((_any(1), a: _any(2))),
  general((b: _any(2), a: _any(1))),
  general((_any(1), 2, _any(3))),
  general((_any(1), _any(true), _any('c'), _any(2.5))),
  general((_any(1), _any((2, 3)), c: _any((a: 4)))),
  general((_any(1), pair<Object, num>(2, 4), c: (a: _any(4)))),
  general((_any(1.5), 2.5, _any(3.5), y: _any(false), z: _any(null))),
  general(0),
  general('(1, 2)'),
  general(null),
];

@pragma('vm:never-inline')
Object? _any(Object? value) => value;

bool _isOneOf<T>(Object? value) => value is T;

void main() {
  for (final (i, a) in values.indexed) {
    for (final (j, b) in again.indexed) {
      if ((a == b) != (i == j)) print('$a == $b: ${a == b}');
      if ((b == a) != (i == j)) print('$b == $a: ${b == a}');
      if (i != j && identical(a, b)) print('$a is identical to $b');
    }
    final b = again[i];
    if (a.hashCode != b.hashCode) print('$a and $b have two hash codes');
    if (a.runtimeType != b.runtimeType) print('$a and $b have two types');
    if ('$a' != '$b') print('$a and $b show two texts');
    if (values.toSet().length != values.length) print('A set has too few.');
    if (!values.toSet().contains(b)) print('A set has no $b.');
  }
  print(values.map((v) => v is! Record ? '-' : v).take(17).toSet().length);
  print(values.first);
  print((values[13], values[1]));
  for (final (name, test) in [
    ('(int, num)', _isOneOf<(int, num)>),
    ('(num, Object)', _isOneOf<(num, Object)>),
    ('({Object a})', _isOneOf<({Object a})>),
    ('(Object?,)', _isOneOf<(Object?,)>),
    ('(int, Record, {({num a}) c})', _isOneOf<(int, Record, {({num a}) c})>),
    ('Record', _isOneOf<Record>),
  ]) {
    for (final list in [values, again]) {
      final found = [
        for (final (i, v) in list.indexed)
          if (test(v)) i,
      ];
      print('$name: $found');
    }
  }
}
