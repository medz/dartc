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
}
