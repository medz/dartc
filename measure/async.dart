// Nanoseconds for each operation of dart:async: the best of several samples.
// Prints "name ns". With an argument, only the names that contain it.
import 'dart:async';

var sink = 0;
var only = '';

/// Runs [run], which does [n] operations, several times in each sample.
Future<void> measure(String name, int n, FutureOr<void> Function() run) async {
  if (!name.contains(only)) return;
  final rounds = (400000 ~/ n).clamp(1, 1000000);
  var best = double.infinity;
  for (var sample = 0; sample < 7; sample++) {
    final watch = Stopwatch()..start();
    for (var i = 0; i < rounds; i++) {
      final done = run();
      if (done is Future) await done;
    }
    final each = watch.elapsedMicroseconds * 1000 / (rounds * n);
    if (each < best) best = each;
  }
  print('$name ${best.toStringAsFixed(2)}');
}

const n = 1000;

Future<int> plain(int i) async => i + 1;
Future<int> value(int i) async => await i + 1;
Future<int> after(Future<int> before) async => await before + 1;
Future<void> nothing() async {}
Future<int> deep(int depth, int i) async => depth == 0 ? i : await deep(depth - 1, i) + 1;
Future<int> deepNow(int depth, int i) async {
  if (depth == 0) return i;
  return deepNow(depth - 1, i);
}
FutureOr<int> either(int i) => i.isEven ? i : Future.value(i);

final class Failure(final int number);
Future<int> fails(int i) async {
  await null;
  throw Failure(i);
}
Future<int> failsAtOnce(int i) async => throw Failure(i);
Future<int> closes(int i) async {
  try {
    return await plain(i);
  } finally {
    sink++;
  }
}
Future<int> manyLocals(int a) async {
  var b = a + 1, c = a + 2, d = a + 3, e = a + 4;
  b += await plain(c);
  c += await plain(d);
  d += await plain(e);
  e += await plain(b);
  return b + c + d + e;
}

Stream<int> counts(int to) async* {
  for (var i = 0; i < to; i++) {
    yield i;
  }
}
Stream<int> countsAwaiting(int to) async* {
  for (var i = 0; i < to; i++) {
    yield await plain(i);
  }
}
Stream<int> nested(int depth, int to) async* {
  if (depth == 0) {
    yield* counts(to);
  } else {
    yield* nested(depth - 1, to);
  }
}
Iterable<int> syncCounts(int to) sync* {
  for (var i = 0; i < to; i++) {
    yield i;
  }
}

Future<void> futures() async {
  await measure('await a value', n, () async {
    var sum = 0;
    for (var i = 0; i < n; i++) sum += await i;
    sink += sum;
  });
  await measure('await null', n, () async {
    for (var i = 0; i < n; i++) await null;
  });
  await measure('await Future.value', n, () async {
    var sum = 0;
    for (var i = 0; i < n; i++) sum += await Future.value(i);
    sink += sum;
  });
  await measure('await one done future', n, () async {
    var sum = 0;
    final done = Future.value(1);
    for (var i = 0; i < n; i++) sum += await done;
    sink += sum;
  });
  await measure('await Future.sync', n, () async {
    var sum = 0;
    for (var i = 0; i < n; i++) sum += await Future.sync(() => i);
    sink += sum;
  });
  await measure('await a FutureOr', n, () async {
    var sum = 0;
    for (var i = 0; i < n; i++) sum += await either(i);
    sink += sum;
  });
  await measure('await async without await', n, () async {
    var sum = 0;
    for (var i = 0; i < n; i++) sum += await plain(i);
    sink += sum;
  });
  await measure('await async void', n, () async {
    for (var i = 0; i < n; i++) await nothing();
  });
  await measure('await async with await', n, () async {
    var sum = 0;
    for (var i = 0; i < n; i++) sum += await value(i);
    sink += sum;
  });
  await measure('await async with four awaits', n, () async {
    var sum = 0;
    for (var i = 0; i < n; i++) sum += await manyLocals(i);
    sink += sum;
  });
  await measure('await async, ten deep', n, () async {
    var sum = 0;
    for (var i = 0; i < n; i++) sum += await deep(10, i);
    sink += sum;
  });
  await measure('return a future, ten deep', n, () async {
    var sum = 0;
    for (var i = 0; i < n; i++) sum += await deepNow(10, i);
    sink += sum;
  });
  await measure('await with try finally', n, () async {
    var sum = 0;
    for (var i = 0; i < n; i++) sum += await closes(i);
    sink += sum;
  });
  await measure('catch an error of async', n, () async {
    for (var i = 0; i < n; i++) {
      try {
        await fails(i);
      } on Failure catch (f) {
        sink += f.number;
      }
    }
  });
  await measure('catch an error thrown at once', n, () async {
    for (var i = 0; i < n; i++) {
      try {
        await failsAtOnce(i);
      } on Failure catch (f) {
        sink += f.number;
      }
    }
  });
  await measure('Completer', n, () async {
    var sum = 0;
    for (var i = 0; i < n; i++) {
      final completer = Completer<int>();
      final result = after(completer.future);
      completer.complete(i);
      sum += await result;
    }
    sink += sum;
  });
  await measure('Completer.sync', n, () async {
    var sum = 0;
    for (var i = 0; i < n; i++) {
      final completer = Completer<int>.sync();
      final result = after(completer.future);
      completer.complete(i);
      sum += await result;
    }
    sink += sum;
  });
  await measure('Completer completed by a microtask', n, () async {
    for (var i = 0; i < n; i++) {
      final completer = Completer<void>();
      scheduleMicrotask(completer.complete);
      await completer.future;
    }
  });
  await measure('chain of then', n, () {
    var last = Future.value(0);
    for (var i = 0; i < n; i++) last = last.then((v) => v + 1);
    return last.then((v) => sink += v);
  });
  await measure('chain of then with futures', n, () {
    var last = Future.value(0);
    for (var i = 0; i < n; i++) last = last.then((v) => Future.value(v + 1));
    return last.then((v) => sink += v);
  });
  await measure('chain of whenComplete', n, () {
    var last = Future.value(0);
    for (var i = 0; i < n; i++) last = last.whenComplete(() => sink++);
    return last.then((v) => sink += v);
  });
  await measure('chain of catchError', n, () {
    var last = Future.value(0);
    for (var i = 0; i < n; i++) last = last.catchError((Object e) => 1);
    return last.then((v) => sink += v);
  });
  await measure('error through then and catchError', n, () async {
    for (var i = 0; i < n; i++) {
      await Future<int>.error(i, StackTrace.empty)
          .then((v) => v + 1)
          .catchError((Object e) => 1);
    }
  });
  await measure('listeners of one future', n, () {
    final completer = Completer<int>();
    for (var i = 0; i < n; i++) completer.future.then((v) => sink += v);
    completer.complete(1);
    return completer.future.then((_) {});
  });
  await measure('Future.wait of 10', n, () async {
    for (var i = 0; i < n; i += 10) {
      final all = await Future.wait([for (var j = 0; j < 10; j++) plain(j)]);
      sink += all.length;
    }
  });
  await measure('Future.wait of 1000', n, () async {
    final all = await Future.wait([for (var j = 0; j < n; j++) plain(j)]);
    sink += all.length;
  });
  await measure('wait of a record of three', n, () async {
    for (var i = 0; i < n; i++) {
      final (a, b, c) = await (plain(1), plain(2), plain(3)).wait;
      sink += a + b + c;
    }
  });
  await measure('Future.any of 10', n, () async {
    for (var i = 0; i < n; i += 10) {
      sink += await Future.any([for (var j = 0; j < 10; j++) plain(j)]);
    }
  });
  await measure('Future.forEach', n, () => Future.forEach(syncCounts(n), (i) async => sink += i));
  await measure('Future.doWhile', n, () {
    var i = 0;
    return Future.doWhile(() async => ++i < n);
  });
  await measure('timeout that is not reached', n, () async {
    for (var i = 0; i < n; i++) sink += await plain(i).timeout(const Duration(seconds: 5));
  });
}

Future<void> tasks() async {
  await measure('scheduleMicrotask', n, () {
    final done = Completer<void>();
    var left = n;
    for (var i = 0; i < n; i++) {
      scheduleMicrotask(() {
        if (--left == 0) done.complete();
      });
    }
    return done.future;
  });
  await measure('microtask after microtask', n, () {
    final done = Completer<void>();
    var left = n;
    void next() => --left == 0 ? done.complete() : scheduleMicrotask(next);
    scheduleMicrotask(next);
    return done.future;
  });
  await measure('Future.microtask', n, () async {
    for (var i = 0; i < n; i++) sink += await Future.microtask(() => i);
  });
  await measure('Future()', n, () async {
    for (var i = 0; i < n; i++) sink += await Future(() => i);
  });
  await measure('Future.delayed zero', n, () async {
    for (var i = 0; i < n; i++) await Future<void>.delayed(Duration.zero);
  });
  await measure('Timer.run, 1000 at once', n, () {
    final done = Completer<void>();
    var left = n;
    for (var i = 0; i < n; i++) {
      Timer.run(() {
        if (--left == 0) done.complete();
      });
    }
    return done.future;
  });
  await measure('Timer made and cancelled', n, () {
    for (var i = 0; i < n; i++) Timer(const Duration(seconds: 5), () {}).cancel();
  });
  for (final waiting in [1000, 100000]) {
    final kept = [
      for (var i = 0; i < waiting; i++) Timer(Duration(seconds: 100 + i * 7919 % 1000), () {}),
    ];
    await measure('Timer made and cancelled among $waiting', n, () {
      for (var i = 0; i < n; i++) Timer(Duration(seconds: 50 + i % 100), () {}).cancel();
    });
    await measure('Timer.run among $waiting', n, () async {
      for (var i = 0; i < n; i++) await Future(() => i);
    });
    for (final t in kept) t.cancel();
  }
  await measure('1000 timers cancelled in another order', n, () {
    final kept = [
      for (var i = 0; i < n; i++) Timer(Duration(milliseconds: 50000 + i * 7919 % 1000), () {}),
    ];
    for (var i = 0; i < n; i++) kept[i * 7 % n].cancel();
  });
  await measure('Zone.run', n, () {
    final zone = Zone.current.fork(zoneValues: {#a: 1});
    for (var i = 0; i < n; i++) sink += zone.run(() => i);
  });
  await measure('Zone value', n, () {
    final zone = Zone.current.fork(zoneValues: {#a: 1});
    zone.run(() {
      for (var i = 0; i < n; i++) sink += Zone.current[#a] as int;
    });
  });
  await measure('runZoned', n, () {
    for (var i = 0; i < n; i++) sink += runZoned(() => i, zoneValues: {#a: i});
  });
  await measure('runZonedGuarded', n, () {
    for (var i = 0; i < n; i++) sink += runZonedGuarded(() => i, (_, _) {})!;
  });
  await measure('await in a zone', n, () {
    final zone = Zone.current.fork(zoneValues: {#a: 1});
    return zone.run(() async {
      for (var i = 0; i < n; i++) sink += await plain(i);
    });
  });
}

Future<void> streams() async {
  await measure('async* and await for', n, () async {
    await for (final v in counts(n)) sink += v;
  });
  await measure('async* that awaits', n, () async {
    await for (final v in countsAwaiting(n)) sink += v;
  });
  await measure('yield* five deep', n, () async {
    await for (final v in nested(5, n)) sink += v;
  });
  await measure('async* and listen', n, () => counts(n).listen((v) => sink += v).asFuture<void>());
  await measure('async* of three', n, () async {
    for (var i = 0; i < n; i += 3) {
      await for (final v in counts(3)) sink += v;
    }
  });
  await measure('sync* and for', n, () {
    for (final v in syncCounts(n)) sink += v;
  });
  await measure('Stream.fromIterable and await for', n, () async {
    await for (final v in Stream.fromIterable(list)) sink += v;
  });
  await measure('Stream.fromIterable and listen', n, () => Stream.fromIterable(list).listen((v) => sink += v).asFuture<void>());
  await measure('Stream.value', n, () async {
    for (var i = 0; i < n; i++) sink += await Stream.value(i).first;
  });
  for (final sync in [false, true]) {
    final kind = sync ? 'sync' : 'async';
    await measure('StreamController $kind', n, () async {
      final controller = StreamController<int>(sync: sync);
      final done = controller.stream.listen((v) => sink += v).asFuture<void>();
      for (var i = 0; i < n; i++) controller.add(i);
      unawaited(controller.close());
      await done;
    });
    await measure('StreamController $kind, event by event', n, () async {
      final controller = StreamController<int>(sync: sync);
      controller.stream.listen((v) => sink += v);
      for (var i = 0; i < n; i++) {
        controller.add(i);
        await null;
      }
      unawaited(controller.close());
    });
    for (final listeners in [1, 4]) {
      await measure('broadcast $kind, $listeners listening', n, () async {
        final controller = StreamController<int>.broadcast(sync: sync);
        for (var i = 0; i < listeners; i++) controller.stream.listen((v) => sink += v);
        for (var i = 0; i < n; i++) controller.add(i);
        await controller.close();
      });
    }
  }
  await measure('StreamController added before listening', n, () async {
    final controller = StreamController<int>();
    for (var i = 0; i < n; i++) controller.add(i);
    unawaited(controller.close());
    await for (final v in controller.stream) sink += v;
  });
  await measure('StreamController made, one event, closed', n, () async {
    for (var i = 0; i < n; i++) {
      final controller = StreamController<int>();
      controller.add(i);
      unawaited(controller.close());
      await for (final v in controller.stream) sink += v;
    }
  });
  Stream<int> source() => Stream.fromIterable(list);
  await measure('map', n, () => source().map((v) => v + 1).forEach((v) => sink += v));
  await measure('where', n, () => source().where((v) => v.isEven).forEach((v) => sink += v));
  await measure('map, where, take, skip', n, () => source().map((v) => v + 1).where((v) => v > 1).skip(1).take(n).forEach((v) => sink += v));
  await measure('asyncMap', n, () => source().asyncMap(plain).forEach((v) => sink += v));
  await measure('expand', n, () => source().expand((v) => [v, v]).forEach((v) => sink += v));
  await measure('distinct', n, () => source().distinct().forEach((v) => sink += v));
  await measure('toList', n, () async => sink += (await source().toList()).length);
  await measure('fold', n, () async => sink += await source().fold(0, (a, b) => a + b));
  await measure('length', n, () async => sink += await source().length);
  await measure('transform from handlers', n, () => source()
      .transform(StreamTransformer<int, int>.fromHandlers(handleData: (v, out) => out.add(v + 1)))
      .forEach((v) => sink += v));
  await measure('StreamIterator', n, () async {
    final it = StreamIterator(source());
    while (await it.moveNext()) sink += it.current;
  });
  await measure('pause and resume', n, () async {
    final done = Completer<void>();
    late final StreamSubscription<int> s;
    s = source().listen((v) {
      s.pause();
      scheduleMicrotask(s.resume);
    }, onDone: done.complete);
    await done.future;
  });
  await measure('pipe', n, () => source().pipe(StreamController<int>()..stream.listen((v) => sink += v)));
  await measure('asBroadcastStream', n, () => source().asBroadcastStream().forEach((v) => sink += v));
}

final list = [for (var i = 0; i < n; i++) i];

Future<void> main(List<String> args) async {
  if (args.isNotEmpty) only = args[0];
  await futures();
  await tasks();
  await streams();
  if (sink == 42) print('');
}
