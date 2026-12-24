// A listener that pauses or cancels stops an async* function at its next
// [yield](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19614-L19856), and leaving an
// [asynchronous for-in](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18583-L18680) cancels before what follows.
import 'dart:async';

Stream<int> count(int n) async* {
  for (var i = 0; i < n; i++) {
    yield i;
  }
}

Stream<int> nested(int n) async* {
  yield -1;
  yield* count(n);
  try {
    yield* count(n);
    await null;
    yield 99;
  } finally {
    print('nested done');
  }
}

Stream<String> failing() async* {
  yield 'a';
  await Future.delayed(Duration(milliseconds: 1));
  throw StateError('oops');
}

Stream<int> forever() async* {
  var i = 0;
  try {
    while (true) yield i++;
  } finally {
    await null;
    print('stopped');
  }
}

Stream<T> twice<T>(Stream<T> s) async* {
  await for (final e in s) {
    yield e;
    yield e;
  }
}

Future<int> sum(Stream<int> s) async {
  var t = 0;
  await for (var e in s) t += e;
  return t;
}

Future<void> main() async {
  print(await sum(count(10)));
  print(await nested(3).toList());
  try {
    await for (final s in failing()) print(s);
  } catch (e) {
    print(e);
  }
  // The cancellation [is awaited](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18647-L18654),
  // so the cleanup of the body comes before what follows the loop.
  await for (final i in forever()) {
    if (i == 3) break;
    print(i);
  }
  print('after');
  print(await twice(count(3)).toList());
  outer:
  for (var k = 0; k < 2; k++) {
    await for (final i in forever()) {
      if (i == 1) continue outer;
      print('$k $i');
    }
  }
  final r = await () async {
    await for (final i in forever()) {
      if (i == 2) return i * 10;
    }
    return -1;
  }();
  print(r);
  // An [await](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16875-L16899) in the body pauses the loop around it, and a controller
  // tells when its [listener ends](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/async/stream_controller.dart#L103-L107).
  final c = StreamController<int>(
    onPause: () => print('pause'),
    onResume: () => print('resume'),
    onCancel: () => print('cancel'),
  );
  c
    ..add(1)
    ..add(2)
    ..close();
  await for (final x in c.stream) {
    print(x);
    if (x == 1) await null;
  }
  print([
    await for (final x in count(4))
      if (x.isEven) x,
  ]);
  final sub = nested(2).listen(print);
  await Future.delayed(Duration(milliseconds: 5));
  await sub.cancel();
  // [After cancel](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/async/stream.dart#L2156-L2173) the
  // listener gets no event, and the future completes after the cleanup. The
  // [yield](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19656-L19660) that was reached returns.
  late StreamSubscription<int> s2;
  s2 = nested(5).listen((e) {
    print('s2 $e');
    if (e == 2) s2.cancel().then((_) => print('c'));
  });
  await Future.delayed(Duration(milliseconds: 5));
  // The loop gets what the listener of its stream passes on.
  await for (final i in Doubled(count(3))) print('doubled $i');
  // The stream can have events of a subtype.
  final Stream<Object?> objects = count(2);
  await for (final o in objects) print('object $o');
  // It pauses while the body waits for something else.
  final waits = StreamController<int>(onPause: () => print('paused'));
  waits
    ..add(1)
    ..add(2)
    ..close();
  await for (final i in waits.stream) {
    print('waits $i');
    if (i == 1) await Future.value();
  }
  // A [paused](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/async/stream.dart#L2211-L2218) subscription
  // fires nothing until it resumes, and loses nothing.
  late StreamSubscription<int> s3;
  s3 = count(5).listen((e) {
    print('s3 $e');
    if (e == 2) {
      s3.pause();
      Timer(Duration(milliseconds: 2), () {
        print('r');
        s3.resume();
      });
    }
  }, onDone: () => print('d3'));
}

/// A stream of the program that hands out the subscription of another one.
final class Doubled(final Stream<int> _stream) extends Stream<int> {
  @override
  StreamSubscription<int> listen(
    void Function(int event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _stream.listen(
    (value) => onData!(2 * value),
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
}
