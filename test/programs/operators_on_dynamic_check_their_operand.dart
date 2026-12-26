/// An operand of an operator on a dynamic receiver [has to have the type that
/// the operator declares](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L13356-L13371).
library;

String attempt(Object? Function() run) {
  try {
    return '${run()}';
  } on TypeError {
    return 'TypeError';
  } on NoSuchMethodError {
    return 'NoSuchMethodError';
  }
}

void main() {
  final values = <dynamic>[
    6,
    1.5,
    true,
    null,
    'a',
    const [1],
    (1, 2),
  ];
  final dynamic integer = values[0], floating = values[1], boolean = values[2];
  for (final dynamic x in values) {
    print([
      for (final run in [
        () => integer & x,
        () => integer | x,
        () => integer ^ x,
        () => integer << x,
        () => integer >> x,
        () => integer >>> x,
        () => boolean & x,
        () => boolean | x,
        () => boolean ^ x,
        () => integer + x,
        () => integer ~/ x,
        () => integer < x,
        () => floating * x,
        () => floating | x,
        () => integer == x,
        () => 3 | x,
        () => true & x,
      ])
        attempt(run),
    ]);
    print([
      attempt(() {
        dynamic value = integer;
        return value |= x;
      }),
      attempt(() {
        final dynamic list = <bool>[true];
        list[0] &= x;
        return list;
      }),
    ]);
  }
}
