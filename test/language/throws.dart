/// Statements that throw and catch.
class Problem {
  final int code;
  final String text;
  Problem(this.code, this.text);

  @override
  String toString() => 'Problem $code: $text';
}

class Special extends Problem {
  Special(int code) : super(code, 'special');
}

class Plain implements Exception {}

class Broken extends Error {
  final double weight;
  Broken(this.weight);
}

int depth(int n, Object thrown) {
  if (n == 0) throw thrown;
  return depth(n - 1, thrown) + 1;
}

/// The first clause that accepts the object runs.
String kind(Object thrown) {
  try {
    depth(3, thrown);
  } on Special catch (e) {
    return 'special ${e.code}';
  } on Problem catch (e) {
    return 'problem ${e.code} ${e.text}';
  } on Exception {
    return 'exception';
  } on Error {
    return 'error';
  } on int catch (e) {
    return 'int ${e + 1}';
  } on String catch (e) {
    return 'string $e';
  } catch (e) {
    return 'other $e';
  }
  return 'none';
}

/// What a finally block does not leave goes on after it.
int leaving(int way) {
  var log = 0;
  for (var i = 0; i < 4; i++) {
    try {
      log = log * 10 + 1;
      if (i == way) continue;
      if (i == way - 4) break;
      if (i == way - 8) return log * 100;
      if (i == way - 12) throw i;
      log = log * 10 + 2;
    } on int catch (e) {
      log = log * 10 + e;
      if (e == 2) return -log;
    } finally {
      log = log * 10 + 3;
    }
    log = log * 10 + 4;
  }
  return log;
}

class Trace {
  String text = '';

  int note(String s, int value) {
    text = '$text$s';
    return value;
  }
}

/// A return evaluates its value before the finally blocks run.
int nested(Trace trace) {
  var x = 1;
  try {
    try {
      return x + trace.note('r', 10);
    } finally {
      x = 5;
      trace.note('a', 0);
    }
  } finally {
    trace.note('b$x', 0);
  }
}

/// A finally block that leaves replaces what was going on.
int replaced() {
  while (true) {
    try {
      throw 'lost';
    } finally {
      break;
    }
  }
  try {
    return 1;
  } finally {
    return 2;
  }
}

/// A continue leaves the try statements on its way to a case.
int continued(int x) {
  var left = 0;
  switch (x) {
    case 0:
      try {
        continue other;
      } finally {
        left = 1;
      }
    other:
    case 1:
      return left + 10;
  }
  return left;
}

(int, String) rethrown(Object thrown) {
  var seen = 0;
  try {
    try {
      seen = 1;
      throw thrown;
    } catch (e) {
      seen += 10;
      if (identical(e, thrown)) rethrow;
    } finally {
      seen += 100;
    }
  } catch (e) {
    return (seen, '${identical(e, thrown)}');
  }
  return (0, '');
}

double preserved(double a, double b, int n) {
  final s = a * 3, t = b + 1;
  try {
    depth(n, Plain());
  } catch (_) {
    return s - t;
  }
  return 0;
}

int failing(List<int> list, dynamic value, int index) {
  try {
    final int n = value;
    return list[index] + n;
  } on TypeError {
    return -1;
  } on ArgumentError catch (e) {
    return e is RangeError ? -2 : -3;
  }
}

void main() {
  print(kind(Special(1)));
  print(kind(Problem(2, 'two')));
  print(kind(Plain()));
  print(kind(Broken(2.5)));
  print(kind(6));
  print(kind('text'));
  print(kind(1.5));
  print(kind(true));
  for (var way = 0; way < 16; way += 3) {
    print(leaving(way));
  }
  print(leaving(14));
  final trace = Trace();
  print(nested(trace));
  print(trace.text);
  print(replaced());
  print(continued(0));
  final result = rethrown(Problem(7, 'x'));
  print('${result.$1} ${result.$2}');
  print(preserved(2.5, 1.25, 20));
  print(failing([4, 5], 3, 1));
  print(failing([4, 5], 'x', 1));
  print(failing([4, 5], 3, 2));
  final add = (int n) => n == 0 ? throw Problem(0, 'zero') : n + 1;
  try {
    print(add(4));
    print(add(0));
  } on Problem catch (e) {
    print(e);
  }
  throw Problem(9, 'last');
}
