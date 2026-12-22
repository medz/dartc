void main() {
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
