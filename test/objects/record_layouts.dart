// Equal layouts can share field operations. The names still determine
// equality, the type and the text of each record.
// [Record members](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/records/feature-specification.md#L705-L771)

final class Stop {
  int comparisons = 0;

  @override
  bool operator ==(Object other) {
    comparisons++;
    return identical(this, other);
  }

  @override
  int get hashCode => 0;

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
  // Only the receiver gets to run its operator when the tags differ.
  final stop = Stop();
  final other = <Object>[stop].single;
  print('${(a: 1) == other} ${stop.comparisons}');
  print('${other == (a: 1)} ${stop.comparisons}');
  // A field can throw before the buffer sees any part of this record.
  try {
    text.write((2, stop));
  } on StateError {
    print(text);
  }
}
