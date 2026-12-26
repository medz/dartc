import 'dart:async';

import 'package:test/test.dart';

import '../../support/async.dart';

void main() {
  group('operations', _operations);
  group('timed', _timed);
  group('consumers', _consumers);
  group('transformers', _transformers);
}

void _operations() {
  Stream<int> numbers() => Stream.fromIterable([1, 2, 3, 4]);

  test('each changes the events as documented', () {
    expect(events(() => numbers().where((v) => v.isEven)), [2, 4, 'done']);
    expect(events(() => numbers().map((v) => v == 2 ? throw 'x' : -v)), [
      -1,
      ['x'],
      -3,
      -4,
      'done',
    ]);
    expect(events(() => numbers().expand((v) => List.filled(v - 1, v))), [
      2,
      3,
      3,
      4,
      4,
      4,
      'done',
    ]);
    expect(events(() => numbers().take(2)), [1, 2, 'done']);
    expect(events(() => numbers().take(0)), ['done']);
    expect(events(() => numbers().skip(3)), [4, 'done']);
    expect(() => numbers().skip(-1), throwsRangeError);
    expect(events(() => numbers().takeWhile((v) => v < 3)), [1, 2, 'done']);
    expect(events(() => numbers().takeWhile((_) => throw 'x')), [
      ['x'],
      'done',
    ]);
    expect(events(() => numbers().skipWhile((v) => v != 3)), [3, 4, 'done']);
    expect(
      events(() => Stream.fromIterable([null, null, 1, 1, 2]).distinct()),
      [null, 1, 2, 'done'],
    );
    expect(events(() => numbers().cast<num>().take(1)), [1, 'done']);
  });

  test('handleError takes the errors that its test accepts', () {
    Stream<int> failing() => numbers().map((v) => v.isOdd ? throw v : v);
    expect(events(() => failing().handleError((_) {}, test: (e) => e == 1)), [
      2,
      [3],
      4,
      'done',
    ]);
  });
}

void _timed() {
  Stream<int> numbers() => Stream.fromIterable([1, 2, 3, 4]);

  test('asyncMap and asyncExpand finish one event before the next', () {
    expect(
      events(
        () => numbers().asyncMap(
          (v) => Future.delayed(Duration(milliseconds: 5 - v), () => v * 10),
        ),
      ),
      [10, 20, 30, 40, 'done'],
    );
    expect(
      events(
        () => numbers().asyncExpand(
          (v) => v == 3 ? null : Stream.fromIterable([v, -v]),
        ),
      ),
      [1, -1, 2, -2, 4, -4, 'done'],
    );
  });

  test('timeout reports a gap and lets its callback end the stream', () {
    Stream<int> slow() => StreamController<int>().stream;
    const limit = Duration(milliseconds: 1);
    expect(events(() => slow().timeout(limit).take(1)), [
      [isA<TimeoutException>()],
    ]);
    expect(
      events(
        () => slow().timeout(
          limit,
          onTimeout: (sink) => sink
            ..add(1)
            ..close(),
        ),
      ),
      [1, 'done'],
    );
    // No code of the program waits where a timer fires.
    final traces = run(
      (log) => slow()
          .timeout(limit)
          .listen(null, onError: (Object _, StackTrace trace) => log(trace)),
    );
    expect(traces, [StackTrace.empty]);
  });

  test('streams of futures and of time', () {
    expect(events(() => Stream.fromFuture(Future.value(1))), [1, 'done']);
    expect(
      events(
        () => Stream.fromFutures([
          Future.delayed(const Duration(milliseconds: 3), () => 1),
          Future<int>.error('x'),
        ]),
      ),
      [
        ['x'],
        1,
        'done',
      ],
    );
    expect(
      events(
        () =>
            Stream.periodic(const Duration(milliseconds: 1), (v) => v).take(3),
      ),
      [0, 1, 2, 'done'],
    );
    expect(events(() => const Stream<int>.empty()), ['done']);
  });
}

void _consumers() {
  Stream<int> numbers() => Stream.fromIterable([1, 2, 3]);

  test('each gives a future of its result', () {
    expect(result(() => numbers().toList()), [1, 2, 3]);
    expect(result(() => numbers().reduce((a, b) => a + b)), 6);
    expect(result(() => numbers().fold('', (a, b) => '$a$b')), '123');
    expect(result(() => numbers().join('-')), '1-2-3');
    expect(result(() => numbers().contains(2)), true);
    expect(result(() => numbers().every((v) => v < 3)), false);
    expect(result(() => numbers().length), 3);
    expect(result(() => numbers().isEmpty), false);
    expect(result(() => numbers().first), 1);
    expect(result(() => numbers().last), 3);
    expect(result(() => numbers().firstWhere((v) => v > 1)), 2);
    expect(result(() => numbers().singleWhere((v) => v > 2)), 3);
    expect(result(() => numbers().elementAt(1)), 2);
    expect(result(() => numbers().drain(7)), 7);
    expect(result(() => numbers().toSet()), {1, 2, 3});
  });

  test('each reports what is missing', () {
    Stream<int> none() => const Stream.empty();
    expect(result(() => none().first), [isStateError]);
    expect(result(() => none().last), [isStateError]);
    expect(result(() => none().reduce((a, b) => a)), [isStateError]);
    expect(result(() => numbers().single), [isStateError]);
    expect(result(() => numbers().elementAt(3)), [isRangeError]);
    expect(result(() => none().firstWhere((_) => true, orElse: () => 4)), 4);
    expect(result(() => Stream<int>.error('x').toList()), ['x']);
    expect(result(() => numbers().forEach((_) => throw 'y')), ['y']);
  });

  test('pipe closes its consumer', () {
    expect(
      run((log) {
        final controller = StreamController<int>();
        controller.stream.listen(log, onDone: () => log('done'));
        numbers().pipe(controller).then((_) => log('piped'));
      }),
      [1, 2, 3, 'done', 'piped'],
    );
  });
}

void _transformers() {
  Stream<int> numbers() => Stream.fromIterable([1, 2, 3]);

  test('fromHandlers gives each event to its handler', () {
    final twice = StreamTransformer<int, int>.fromHandlers(
      handleData: (v, sink) => sink
        ..add(v)
        ..add(v),
      handleDone: (sink) => sink
        ..add(0)
        ..close(),
    );
    expect(events(() => numbers().transform(twice)), [
      1,
      1,
      2,
      2,
      3,
      3,
      0,
      'done',
    ]);
    final stop = StreamTransformer<int, int>.fromHandlers(
      handleData: (v, sink) => v == 2 ? sink.close() : sink.add(v),
    );
    expect(events(() => numbers().transform(stop)), [1, 'done']);
  });

  test('onListen makes the subscription', () {
    final negate = StreamTransformer<int, int>(
      (stream, cancelOnError) =>
          stream.map((v) => -v).listen(null, cancelOnError: cancelOnError),
    );
    expect(events(() => numbers().transform(negate)), [-1, -2, -3, 'done']);
    expect(events(() => numbers().transform(negate.cast<int, num>())), [
      -1,
      -2,
      -3,
      'done',
    ]);
  });

  test('eventTransformed pipes through a sink', () {
    expect(
      events(() => Stream<int>.eventTransformed(numbers(), _Doubling.new)),
      [2, 4, 6, 'done'],
    );
  });
}

final class _Doubling(final EventSink<int> _output)
    implements EventSink<dynamic> {
  @override
  void add(dynamic event) => _output.add((event as int) * 2);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _output.addError(error, stackTrace);

  @override
  void close() => _output.close();
}
