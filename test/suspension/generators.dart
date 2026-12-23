/// Shows when each part of a body runs.
Iterable<int> _shown(String name) sync* {
  print('$name 1');
  yield 1;
  print('$name 2');
  yield 2;
  print('$name ends');
}

/// [A call](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12779-L12799) runs none of the body, and neither does
/// an iterator that is never advanced. Each yield [stops](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19698-L19708)
/// it until the next move.
void _lazily() {
  final values = _shown('a');
  final idle = values.iterator, one = values.iterator;
  print('made');
  one.moveNext();
  print('at ${one.current}');
  final two = values.iterator..moveNext();
  one.moveNext();
  print('${one.current} ${two.current}');
  print('${one.moveNext()} ${one.moveNext()}');
  print(identical(idle, one));
}

void main() {
  _lazily();
  final log = <String>[];
  print(_tangled(60, log).toList());
  print(log);
  final numbers = _below(3), first = numbers.iterator;
  first
    ..moveNext()
    ..moveNext();
  final second = numbers.iterator..moveNext();
  print('${first.current} ${second.current}');
  final failing = _failing().iterator..moveNext();
  try {
    failing.moveNext();
  } on StateError catch (e) {
    print('${e.message} ${failing.moveNext()}');
  }
  print(_caught().toList());
  print(_walked([5, 6, 7], 4));
}

/// Loops over calls that nothing else sees, one of which can fail.
String _walked(List<int> numbers, int end) {
  var sum = 0, index = 0;
  for (final a in _below(end)) {
    for (final b in _below(a)) {
      if (b == 2) break;
      sum = sum * 10 + b;
    }
  }
  try {
    for (final number in _each(numbers, end)) {
      sum += number;
      index++;
    }
  } on RangeError {
    return '$sum $index';
  }
  return 'no error';
}

Iterable<int> _each(List<int> numbers, int end) sync* {
  for (var i = 0; i < end; i++) {
    yield numbers[i];
  }
}

Iterable<int> _below(int end) sync* {
  for (var i = 0; i < end; i++) {
    yield i;
  }
}

/// Stops inside nested loops, a handler and a finally block, with values of
/// each kind to keep.
Iterable<int> _tangled(int limit, List<String> log) sync* {
  var a = 0, b = 1, d = 0.5, seen = '';
  outer:
  for (var i = 0; ; i++) {
    for (var j = 0; j < i; j++) {
      try {
        if (j == 2) continue outer;
        yield a + j;
        (a, b) = (b, a + b);
        d *= 2;
        seen += '$i';
        if (a > limit) throw StateError(seen);
      } on StateError catch (e) {
        log.add('${e.message} $d');
        yield -1;
        break outer;
      } finally {
        log.add('$i$j');
        if (i.isEven) yield 100 + i;
      }
    }
  }
  yield* [for (final line in log) line.length];
}

Iterable<int> _failing() sync* {
  yield 1;
  throw StateError('stopped');
}

Iterable<int> _caught() sync* {
  try {
    yield* _failing();
  } on StateError {
    yield 2;
  }
}
