// Two sums that depend on nothing else can share the work wherever they stand.
// What a program can see of the code around them stays in order.
import 'dart:async';
import 'dart:collection';
import 'dart:math';

int fold(int end, int seed) {
  var x = seed;
  for (var i = 0; i < end; i++) {
    x = (x * 31 + i) & 0x7fffffff;
  }
  return x;
}

final class Shown(final int value) {
  /// Which keys a map asked for their hash, however often it did.
  static final hashed = <int>{};

  @override
  bool operator ==(Object other) => other is Shown && other.value == value;

  @override
  int get hashCode {
    hashed.add(value);
    return 1;
  }

  @override
  String toString() {
    print('text $value');
    return '<$value>';
  }
}

final class Steps() extends Iterable<int> {
  @override
  Iterator<int> get iterator => Step();
}

final class Step() implements Iterator<int> {
  int left = 2;

  @override
  int get current => left;

  @override
  bool moveNext() {
    print('move $left');
    return left-- > 0;
  }
}

final class Asked() implements Pattern {
  @override
  Iterable<Match> allMatches(String string, [int start = 0]) => const [];

  @override
  Match? matchAsPrefix(String string, [int start = 0]) {
    print('match $start');
    return null;
  }
}

/// Shows [what] and gives nothing to a sum.
int show(String what) {
  print(what);
  return 0;
}

void widened(int n, List<num> to) {
  final a = fold(n, 37), b = fold(n + 1, 53);
  try {
    to
      ..add(a + b)
      ..add(1.5);
  } on TypeError {
    print(to);
  }
}

void prefixes(int n, String text) {
  final a = fold(n, 37), b = fold(n + 1, 53);
  print('$a$b'.startsWith(text) || text.startsWith(Asked(), a & 1));
  try {
    text.startsWith(Asked(), b);
  } on RangeError {
    print('range');
  }
}

void iterated(int n, Iterable<int> values) {
  for (final value in values) {
    print(fold(n, 37) + fold(n + 1, 53));
    if (value == 1) break;
  }
}

List<int> literal(int n, Iterable<int> values) => [
  if (show('if') == 0) fold(n, 37) + fold(n + 1, 53),
  for (final value in values) value,
  show('last'),
];

/// The first element that throws ends a literal.
void broken(int n, Iterable<int> values) {
  try {
    print({
      show('key'): fold(n, 37) + fold(n + 1, 53),
      for (final value in values) value: 1 ~/ value,
      show('never'): 0,
    });
  } on UnsupportedError {
    print('error');
  }
}

/// A key whose hash is work that can be shared, though what compares is seen.
final class Costly(final int n) {
  @override
  bool operator ==(Object other) {
    print('compare');
    return other is Costly && other.n == n;
  }

  @override
  int get hashCode => fold(n, 37) + fold(n + 1, 53);
}

void hashed(int n) {
  final set = HashSet<Costly>()..add(Costly(n));
  print(set.contains(Costly(n)));
  print(Costly(n).hashCode);
}

void keys(int n, Map<Object, int> map) {
  final a = fold(n, 37), b = fold(n + 1, 53);
  map[Shown(1)] = a;
  print(Shown.hashed);
  map[Shown(2)] = b;
  print(Shown.hashed);
  print(map.values.reduce((x, y) => x + y));
}

void text(int n, StringBuffer to) {
  final a = fold(n, 37), b = fold(n + 1, 53);
  to
    ..write(Shown(1))
    ..write('${a + b} ${Shown(2)}');
  print(to);
}

void drawn(int n, Random one, Random two) {
  final first = one.nextInt(9);
  final a = fold(n, 37), b = fold(n + 1, 53);
  final second = one.nextInt(9);
  print(a + b);
  print(first == two.nextInt(9) && second == two.nextInt(9));
}

void thrown(int n, Object error) {
  try {
    final a = fold(n, 37), b = fold(n + 1, 53);
    print(a + b);
    throw error;
  } catch (e) {
    print(identical(e, error));
    print('$e');
  }
}

Iterable<int> yielded(int n) sync* {
  while (true) {
    print('step');
    yield fold(n, 37) + fold(n + 1, 53);
  }
}

Future<int> awaited(int n, Future<int> before) async {
  try {
    final value = await before;
    return value + fold(n, 37) + fold(n + 1, 53);
  } finally {
    print('finally');
  }
}

Stream<int> streamed(int n) async* {
  try {
    while (true) {
      print('step');
      yield fold(n, 37) + fold(n + 1, 53);
    }
  } finally {
    print('finally');
  }
}

/// A stream that delegates waits for its listener between two events, also
/// with those of the other stream.
Stream<int> delegated(int n) async* {
  print('before');
  yield* streamed(n).take(2);
  print('after');
  yield 0;
}

Future<void> paused(int n) async {
  final done = Completer<void>(), events = <int>[];
  late final StreamSubscription<int> subscription;
  subscription = delegated(n).listen((event) {
    events.add(event);
    subscription.pause();
    Timer.run(() {
      print('resume');
      subscription.resume();
    });
  }, onDone: done.complete);
  await done.future;
  print(events);
}

void zoned(int n) => runZoned(
  () {
    Timer.run(() => print('timer'));
    scheduleMicrotask(() {
      print(fold(n, 37) + fold(n + 1, 53));
      scheduleMicrotask(() => print('next'));
    });
    print('turn');
  },
  zoneSpecification: ZoneSpecification(
    print: (self, parent, zone, line) => parent.print(zone, '> $line'),
  ),
);

/// One sum, then something to see, then the other.
void ordered(int n) {
  final a = fold(n, 37);
  print('between');
  final b = fold(n + 1, 53);
  print(a + b);
}

void main(List<String> args) async {
  final n = int.parse(args[1]);
  switch (args.first) {
    case 'widened':
      widened(n, <int>[]);
    case 'prefixes':
      prefixes(n, args.first);
    case 'iterated':
      iterated(n, Steps());
    case 'literal':
      print(literal(n, Steps()));
    case 'broken':
      broken(n, Steps());
    case 'hashed':
      hashed(n);
    case 'keys':
      keys(n, {});
    case 'text':
      text(n, StringBuffer());
    case 'drawn':
      drawn(n, Random(n), Random(n));
    case 'thrown':
      thrown(n, Shown(3));
    case 'yielded':
      print(yielded(n).first);
    case 'awaited':
      final sum = awaited(n, Future.value(0));
      print('caller');
      print(await sum);
    case 'streamed':
      await for (final sum in streamed(n)) {
        print(sum);
        break;
      }
    case 'paused':
      await paused(n);
    case 'zoned':
      zoned(n);
    case 'ordered':
      ordered(n);
  }
}
