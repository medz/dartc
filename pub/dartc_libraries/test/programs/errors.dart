void main() {
  // Error.safeToString runs no code of the object's class.
  assert(Error.safeToString('a"\n\u{1}') == r'"a\"\n\x01"');
  assert(Error.safeToString(_Loud()) == "Instance of '_Loud'");
  assert(Error.safeToString(null) == 'null');

  final RangeError range = RangeError.range(5, 0, 2, 'at');
  assert(range.start == 0 && range.end == 2 && range.invalidValue == 5);
  assert('$range'.contains('at') && '$range'.contains('0..2'));
  final ArgumentError argument = range;
  assert(argument.name == 'at');

  final RangeError index = RangeError.index(3, 'abc');
  assert(index is IndexError && index.length == 3);
  assert(index.start == 0 && index.end == 2);

  assert(RangeError.checkValidRange(1, null, 4) == 4);
  assert(_throwsRange(() => RangeError.checkValidRange(3, 2, 4)));
  assert(_throwsRange(() => RangeError.checkValidRange(0, 5, 4)));
  assert(_throwsRange(() => RangeError.checkNotNegative(-1)));
  assert(_throwsRange(() => RangeError.checkValidIndex(3, 'abc')));
  assert(RangeError.checkValueInInterval(3, 3, 3) == 3);

  // The description holds the line and 1-based character of the offset.
  final format = const FormatException(
    'Bad',
    'one\r\ntwo\nthree',
    7,
  ).toString();
  assert(format.contains('Bad') && format.contains('two'));
  assert(!format.contains('one') && !format.contains('three'));
  assert(format.contains('line 2, character 3'));
}

bool _throwsRange(int Function() check) {
  try {
    check();
  } on RangeError {
    return true;
  }
  return false;
}

final class _Loud() {
  @override
  String toString() => throw StateError('called');
}
