// Record comparison and formatting use the shape even when the program never
// asks for a Type.
// [Record equality and identity](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L705-L790)

void main() {
  final values = <Object>[
    (a: 1),
    (b: 2),
    (c: 3),
    (d: 4),
    (e: 5),
    (f: 6),
    (g: 7),
    (h: 8),
    (i: 9),
    (i: 9.0),
  ];
  final a = values[8], b = values.last;
  print('$a $b');
  print(a == b);
  print(identical(a, b));
}
