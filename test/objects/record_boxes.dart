// A record is the same value whatever static types it had where it was made: it
// equals each record of its shape with equal fields and has the types that its
// fields have.
// [Record type tests and equality](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L723-L771)

final class const Mark(final int x) {
  @override
  bool operator ==(Object other) => other is Mark && other.x == x;

  @override
  int get hashCode => x;

  @override
  String toString() => 'Mark $x';
}

/// A record whose fields have any types.
(T, U) pair<T, U>(T a, U b) => (a, b);

/// A value that only its class tells.
@pragma('vm:never-inline')
Object? general(Object? value) => value;

String types(Object? v) => [
  if (v is (String, int)) '(String, int)',
  if (v is (String, int)?) '(String, int)?',
  if (v is (String, double)) '(String, double)',
  if (v is (String, num)) '(String, num)',
  if (v is (int?, String?)) '(int?, String?)',
  if (v is (int, int)) '(int, int)',
  if (v is (Object, Object)) '(Object, Object)',
  if (v is (Object?, Object?)) '(Object?, Object?)',
  if (v is (Mark, (int, double))) '(Mark, (int, double))',
  if (v is ({int a, String b})) '({int a, String b})',
  if (v is Record) 'Record',
].join(' ');

String matched(Object? value) => switch (value) {
  (String s, int i) => '$s and the int $i',
  (var a, double d) => '$a and the double $d',
  (int a, String b) => 'the int $a and $b',
  (:int a, :var b) => 'a: $a, b: $b',
  (List<int> list, 7) => 'the list $list and 7',
  (var a, var b) => '$a and $b',
  (_,) => 'one field',
  ((int x, _), _, _) => 'three fields and $x',
  (String _, final int c, b: double d, :var z) => '$c $d $z',
  null => 'null',
  _ => 'none',
};

String matchedAs<T>(Object value) =>
    value is (T, int) ? '$T: ${value.$1}, ${value.$2}' : 'no $T';

void refuses(String what, void Function() action) {
  try {
    action();
    print('$what is allowed');
  } on Error {
    print('$what fails');
  }
}

/// A list of pairs through wider types.
void covariance() {
  final exact = [('a', 1), ('b', 2)];
  final List<(Object, Object)> wide = exact;
  final List<(Object?, Object?)> wider = exact;
  print('${wide.first.$1} ${wide.first.$2} ${wide.contains(('b', 2))}');
  refuses('a double', () => wider.add(('c', 2.5)));
  refuses('null', () => wider.add(('c', null)));
  wider.add(pair<Object?, Object?>('c', 3));
  print(exact.last.$2 + 1);
  final counts = {('a', 1): 1, ('b', 2): 2};
  print(counts[general(pair<Object, Object>('b', 2)) as (Object, Object)]);
  print(counts.containsKey(('b', 2.5)));
  for (final (String, int)? held in [('d', 4), null]) {
    print(held?.$2);
  }
}

void dynamics() {
  dynamic record = (42, 'text', k: 1.25);
  print(record.$1 + 1);
  print(record.k * 2);
  refuses('a missing field', () => record.missing);
  record = pair<Object, Object>(42, 1.25);
  print(record.$2 * 2);
  final (num, Object) wide = (1, 2.5);
  print('${wide is (int, double)} ${general(wide) is (int, double)}');
  print('${general(wide) is (double, double)}');
}

void main() {
  final values = [
    ('a', 1),
    ('a', 1.5),
    pair<Object, Object>('a', 1),
    pair<Object?, Object?>('a', null),
    pair('a', 1),
    (1, 2),
    (a: 1, b: 'x'),
    (b: 'x', a: 1),
    ((1, 2), 'q', 3),
    (1.5, 'x'),
    (1, 'x'),
    (Mark(3), (4, 5.5)),
    ('b', true),
    (null, 1 << 62),
    ('big', 1 << 63),
    ('zero', -0.0),
    ('zero', 0.0),
    ('zero', 0),
    (),
    (1,),
    ('a', general(1) as int?),
    ('a', general(1.5) as num),
    const ('a', 1),
    const ([1], 7),
    ('q', 3, z: 4, b: 5.5),
    null,
    5,
    'x',
  ];
  for (final value in values) {
    print('${types(value)}: ${matched(value)}');
  }
  for (final (i, a) in values.indexed) {
    final equal = [
      for (final (j, b) in values.indexed)
        if (a == b) j,
    ];
    print('$i equals $equal');
    for (final j in equal) {
      if (a.hashCode != values[j].hashCode) print('$i and $j hash apart');
    }
  }
  // A NaN is unequal to itself, so a record with one is too.
  final nan = general(('nan', double.nan));
  print(nan == nan);
  print(matchedAs<int>((1, 2)));
  print(matchedAs<String>((1, 2)));
  print(matchedAs<num>((1.5, 2)));
  final made = general(pair<Object, Object>('a', 1));
  print(made.runtimeType == general(('a', 1)).runtimeType);
  print(made.runtimeType);
  covariance();
  dynamics();
}
