// A division by a number in a loop may be done by other operations. Its result
// is the only one with a rest of the sign of what is divided, nearer to zero
// than the divisor.
void _check(int x, int divisor, int quotient, int modulo) {
  final rest = x - quotient * divisor;
  final fits = x < 0
      ? rest <= 0 && rest > -divisor
      : rest >= 0 && rest < divisor;
  if (!fits || modulo != (rest < 0 ? rest + divisor : rest)) {
    print('$x by $divisor: $quotient, $modulo');
  }
}

/// Numbers about the ends of the range and about multiples of [divisor].
List<int> _numbers(int divisor) {
  const most = 0x7fffffffffffffff, least = -most - 1;
  final last = most ~/ divisor;
  return [
    for (var i = 0; i < 4; i++) ...[most - i, least + i],
    for (final factor in [0, 1, 2, 3, last ~/ 2, last - 1, last])
      if (factor <= last)
        for (final more in [-1, 0, 1]) ...[
          factor * divisor + more,
          -factor * divisor + more,
        ],
  ];
}

void _by3(List<int> numbers) {
  for (final x in numbers) {
    _check(x, 3, x ~/ 3, x % 3);
    if (x >= 0) _check(x, 3, x ~/ 3, x % 3);
  }
}

void _by7(List<int> numbers) {
  for (final x in numbers) {
    _check(x, 7, x ~/ 7, x % 7);
    if (x >= 0) _check(x, 7, x ~/ 7, x % 7);
  }
}

void _by10(List<int> numbers) {
  for (final x in numbers) {
    _check(x, 10, x ~/ 10, x % 10);
    if (x >= 0) _check(x, 10, x ~/ 10, x % 10);
  }
}

void _by641(List<int> numbers) {
  for (final x in numbers) {
    _check(x, 641, x ~/ 641, x % 641);
    if (x >= 0) _check(x, 641, x ~/ 641, x % 641);
  }
}

void _by1000000007(List<int> numbers) {
  for (final x in numbers) {
    _check(x, 1000000007, x ~/ 1000000007, x % 1000000007);
    if (x >= 0) _check(x, 1000000007, x ~/ 1000000007, x % 1000000007);
  }
}

void _by4294967297(List<int> numbers) {
  for (final x in numbers) {
    _check(x, 4294967297, x ~/ 4294967297, x % 4294967297);
    if (x >= 0) _check(x, 4294967297, x ~/ 4294967297, x % 4294967297);
  }
}

void _by4611686018427387905(List<int> numbers) {
  for (final x in numbers) {
    _check(
      x,
      4611686018427387905,
      x ~/ 4611686018427387905,
      x % 4611686018427387905,
    );
    if (x >= 0)
      _check(
        x,
        4611686018427387905,
        x ~/ 4611686018427387905,
        x % 4611686018427387905,
      );
  }
}

void _by9223372036854775807(List<int> numbers) {
  for (final x in numbers) {
    _check(
      x,
      9223372036854775807,
      x ~/ 9223372036854775807,
      x % 9223372036854775807,
    );
    if (x >= 0)
      _check(
        x,
        9223372036854775807,
        x ~/ 9223372036854775807,
        x % 9223372036854775807,
      );
  }
}

void main() {
  _by3(_numbers(3));
  _by7(_numbers(7));
  _by10(_numbers(10));
  _by641(_numbers(641));
  _by1000000007(_numbers(1000000007));
  _by4294967297(_numbers(4294967297));
  _by4611686018427387905(_numbers(4611686018427387905));
  _by9223372036854775807(_numbers(9223372036854775807));
  print('done');
}
