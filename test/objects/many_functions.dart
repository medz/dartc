// A call of a function object runs that function, however many it can be.
// [Function invocation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L22484-L22488)

class Adder {
  Adder(this.by);
  int by;
  num add(num x, {num z = 1}) => x + by * z;
}

T same<T extends num>(T x) => x;

void main() {
  final offset = DateTime(2000).year;
  final functions = <num Function(int)>[
    (x) => x + 0,
    (x) => x * offset + 1,
    (x) => x / 2 + 2,
    (x) => throw StateError('3'),
    (x) => x + 4,
    (x) => x * offset + 5,
    (x) => x / 2 + 6,
    (x) => throw StateError('7'),
    (x) => x + 8,
    (x) => x * offset + 9,
    (x) => x / 2 + 10,
    (x) => throw StateError('11'),
    (x) => x + 12,
    (x) => x * offset + 13,
    (x) => x / 2 + 14,
    (x) => throw StateError('15'),
    (x) => x + 16,
    (x) => x * offset + 17,
    (x) => x / 2 + 18,
    (x) => throw StateError('19'),
    same,
    Adder(4).add,
    Adder(5).add,
    int.parse('7').compareTo,
  ];
  for (final (i, f) in functions.indexed) {
    try {
      print('${f(i)} ${functions[functions.length - 1 - i](3)}');
    } on StateError catch (e) {
      print(e.message);
    }
  }
  for (final Function f in functions) {
    try {
      print(Function.apply(f, [2], {#z: 3}));
    } on NoSuchMethodError {
      print('no z');
    }
  }
  print(takeRecords([(7, null), (8, 9)]));
  print(testFunctions(functions.first));
}

/// Functions of one type take a record as it is or as any object. A list of
/// functions that take other records cannot be asked for these.
String takeRecords(List<(int, int?)> records) {
  final functions = <Object? Function((int, int?))>[
    (r) => r.$1 + (r.$2 ?? 0),
    (Object r) => '0$r',
    (Object? r) => '1$r',
    (Object r) => '2${r is (int, int)}',
    (Object r) => '3${r == (7, null)}',
    ((num, Object?) r) => r.$1 / 2,
    (Object r) => '4${r is (int, Null)}',
    (Record r) => '5$r',
    (Object r) => '6${(8, 9) == r}',
    (Object r) => '9${r is Function}',
    (dynamic r) => '7${r.$1}',
  ];
  final others = <Object? Function((int, String))>[
    (r) => r.$2.length,
    (Object r) => '8$r',
  ];
  return [
    for (final r in records)
      for (final (i, f) in functions.indexed) '${f(r)}|${functions[i ~/ 2](r)}',
    for (final f in others) f((1, 'one')),
  ].join(' ');
}

/// The type of a function that holds a type argument is not known before it
/// runs.
String testFunctions(Object other) {
  List<Object> of<T>(T x) => [
    (T a) => x,
    (T a, T b) => x,
    ([T? a]) => x,
    ({T? a}) => x,
    () => x,
    (List<T> a) => x,
    (T a) => <T>[x],
    (T a, [T? b]) => x,
    (T a, {T? b}) => x,
    ({required T a}) => x,
  ];
  return [
    for (final f in [...of<int>(1), ...of<String>('s'), other])
      [
        if (f is int Function(int)) 'a',
        if (f is Object Function(String)) 'b',
        if (f is String Function()) 'c',
        if (f is num Function(int, int)) 'd',
        if (f is Object Function({int a})) 'e',
        if (f is Object Function(Never)) 'f',
      ].join(),
  ].join(' ');
}
