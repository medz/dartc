// Functions that move to where they are called, with a handler around them.
// What they throw goes there, but for what they handle themselves.

class Meter {
  int depth = 0, runs = 0;
  final log = <String>[];

  void enter(void Function() work) {
    final before = depth++;
    try {
      ++runs;
      work();
      note('done');
    } finally {
      depth = before;
      log.add('left $before');
    }
  }

  void note(String text) => log.add(text);
}

int only(int n, List<int> values) {
  // Nothing else calls this one.
  if (n < 0) throw StateError('below $n');
  var sum = 0;
  for (final v in values) {
    if (v == n) throw v;
    sum += checked(v);
  }
  return sum;
}

int checked(int n) => n > 90 ? throw ArgumentError.value(n) : n + 1;

String guarded(int n, List<int> values) {
  var step = 'none';
  try {
    step = 'sum';
    final sum = only(n, values);
    step = 'text';
    return '$step $sum';
  } on int catch (e) {
    return 'number $e at $step';
  } on ArgumentError catch (e) {
    return 'argument ${e.invalidValue} at $step';
  } catch (e) {
    return '$e at $step';
  } finally {
    ends++;
  }
}

var ends = 0;

int inner(String text) {
  try {
    return int.parse(text);
  } on FormatException {
    if (text.isEmpty) rethrow;
    return -text.length;
  } finally {
    ends += 10;
  }
}

int outer(List<String> texts) {
  var total = 0;
  for (final text in texts) {
    try {
      total += inner(text);
      if (total > 100) break;
    } catch (e) {
      total += 1000 + ends;
      continue;
    } finally {
      total++;
    }
  }
  return total;
}

Never fail(Object with_) => throw with_;

bool fails(Object with_) {
  try {
    fail(with_);
  } catch (e) {
    return identical(e, with_);
  }
}

(int, String) pair(int n) => n == 3 ? throw 'three' : (n * 2, 'p$n');

String pairs() {
  final out = StringBuffer();
  for (var i = 0; i < 5; i++) {
    try {
      final (a, b) = pair(i);
      out.write('$a$b ');
    } catch (e) {
      out.write('$e ');
    }
  }
  return '$out';
}

void main() {
  final meter = Meter();
  meter.enter(() => meter.enter(() => meter.note('in ${meter.depth}')));
  try {
    meter.enter(() => throw 'out');
  } catch (e) {
    meter.note('$e ${meter.depth}');
  }
  print('${meter.runs} ${meter.depth} ${meter.log}');
  print(guarded(5, [1, 2, 3]));
  print(guarded(2, [1, 2, 3]));
  print(guarded(5, [1, 95, 5]));
  print(guarded(-1, []));
  print(ends);
  print(outer(['12', 'x', '', 'abc', '70', '', '200', '1']));
  print(ends);
  print([
    for (final e in ['a', 1, 2.5, meter]) fails(e),
  ]);
  print(pairs());
}
