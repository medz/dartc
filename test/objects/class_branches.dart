/// Branches that only ask for the class of a value: null, a bool, a small int
/// and a large one that is an object, a double and other objects.
final class Thing(final int number);

const _none = -1;

int _cast(Object? v) {
  try {
    return (v as int) + 1;
  } on TypeError {
    return _none;
  }
}

int _castOrNull(Object? v) {
  try {
    return (v as int?) ?? 5;
  } on TypeError {
    return _none;
  }
}

String _names(Object? v) {
  final found = <String>[];
  if (v is int) found.add('int');
  if (v is! int) found.add('no int');
  if (v is int?) found.add('int?');
  if (v is bool) found.add('bool');
  if (v is num) found.add('num');
  if (v is double) found.add('double');
  if (v is String) found.add('String');
  if (v is Thing) found.add('Thing');
  if (v is Null) found.add('Null');
  return found.join(' ');
}

/// The int is taken out behind the test, with others on the way.
int _sum(List<Object?> values) {
  var sum = 0, others = 0;
  for (final v in values) {
    if (v is int) {
      sum += v ^ others;
    } else if (v is Thing) {
      sum -= v.number;
    } else {
      others++;
    }
  }
  return sum * 100 + others;
}

/// The answer goes to a block that others lead to as well.
int _either(Object? v, bool other) {
  if (v is int || other) return v is int ? v : 1;
  return v is bool ? 2 : 3;
}

int _switched(Object? v) => switch (v) {
  null => 0,
  final bool b => b ? 1 : 2,
  final int n when n.isEven => n,
  int() => 3,
  double() => 4,
  Thing(:final number) => number,
  _ => 5,
};

void main() {
  final values = <Object?>[
    null,
    false,
    true,
    0,
    1,
    -1,
    7,
    8,
    (1 << 62) - 1,
    1 << 62,
    -(1 << 62),
    -(1 << 62) - 1,
    (1 << 63) - 1,
    1 << 63,
    0.0,
    -0.5,
    '',
    'text',
    Thing(9),
    [1],
  ];
  for (final v in values) {
    print(
      '${_names(v)}: ${_cast(v)} ${_castOrNull(v)} ${_either(v, false)} '
      '${_either(v, true)} ${_switched(v)}',
    );
  }
  print(_sum(values));
  var sum = 0;
  for (final v in values.whereType<int>().toList().cast<int>()) {
    sum ^= v;
  }
  print(sum);
  final objects = <Object?>[for (var i = 0; i < 100; i++) i << (i % 63)];
  for (final v in objects.cast<int>()) {
    sum += v;
  }
  print(sum);
}
