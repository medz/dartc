// `==` with a String or null on either side, whatever is known of the other.
// The operator of the left operand decides unless one of both is null.
// [Equality](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16459-L16471)

/// Equal to what a String cannot be equal to in return.
final class const Name(final String text) {
  @override
  bool operator ==(Object other) =>
      other is Name && other.text == text || other == text;

  @override
  int get hashCode => text.hashCode;
}

/// Two parts that a program joins when it runs.
String joined(String a, String b) => '$a$b';

@pragma('vm:never-inline')
String? optional(List<String?> values, int i) => values[i];

@pragma('vm:never-inline')
Object? general(List<Object?> values, int i) => values[i];

void main() {
  final texts = [null, '', 'one', joined('o', 'ne'), 'on\u{e9}', 'on\u4e00'];
  final others = [...texts, 1, 1.5, true, const Name('one'), ('one',), Name];
  for (var i = 0; i < texts.length; i++) {
    final a = optional(texts, i);
    final row = StringBuffer();
    for (var j = 0; j < others.length; j++) {
      final b = general(others, j);
      row.write(a == b ? 1 : 0);
      row.write(b == a ? 1 : 0);
      if (a != null) {
        row.write(a == b ? 1 : 0);
        row.write(b == a ? 1 : 0);
      }
      row.write(' ');
    }
    print(row);
    print([
      for (var j = 0; j < texts.length; j++)
        if (a == optional(texts, j)) j,
    ]);
    print('${a == 'one'} ${'one' == a} ${a != ''} ${a == null}');
  }
}
