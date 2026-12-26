// Record comparison and formatting use the shape even when the program never
// asks for a Type.
// [Record equality and identity](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/records/feature-specification.md#L705-L790)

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
