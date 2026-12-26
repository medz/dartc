// Equal layouts can share field operations. The names still determine
// equality, the type and the text of each record.
// [Record members](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L705-L771)

final class Stop {
  @override
  String toString() => throw StateError('stop');
}

void main() {
  final values = <Object>[];
  final text = StringBuffer();
  void add(Object value) {
    values.add(value);
    text.write(value);
  }

  add((a: 1));
  add((b: 1));
  add((c: 1));
  add((d: 1));
  add((e: 1));
  add((f: 1));
  add((g: 1));
  add((h: 1));
  add((1,));
  add((a: 1));
  print(values.toSet().length);
  print({for (final value in values) value.runtimeType}.length);
  print(identical(values.first, values[1]));
  print(values);
  // A field can throw before the buffer sees any part of this record.
  try {
    text.write((2, Stop()));
  } on StateError {
    print(text);
  }
}
