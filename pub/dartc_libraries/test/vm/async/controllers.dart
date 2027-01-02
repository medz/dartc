import 'dart:async';

import 'package:dartc_libraries/event_loop.dart';
import 'package:test/test.dart';

import '../../support/async.dart';

void main() {
  group('controllers', _controllers);
  group('added', _added);
  group('broadcasts', _broadcasts);
  group('abandoned', _abandoned);
  group('derived', _derived);
  group('ends', _ends);
  group('the error of a cancel', _failedCancels);
  group('subscriptions', _subscriptions);
}

void _controllers() {
  test('events wait for the listener and come in microtasks', () {
    expect(
      run((log) {
        final controller = StreamController<int>(onListen: () => log('listen'))
          ..add(1)
          ..addError('x');
        controller.stream.listen(log, onError: log, onDone: () => log('done'));
        controller
          ..add(2)
          ..close().then((_) => log('closed'));
        log('body');
      }),
      ['listen', 'body', 1, 'x', 2, 'done', 'closed'],
    );
  });

  test('only one listener, and nothing after close', () {
    final controller = StreamController<int>()..close();
    controller.stream.listen(null);
    expect(() => controller.stream.listen(null), throwsStateError);
    expect(() => controller.add(1), throwsStateError);
    expect(controller.isClosed, isTrue);
    runEventLoop();
  });

  test('reports pauses once, and cancel waits for its callback', () {
    expect(
      run((log) {
        final controller = StreamController<int>(
          onPause: () => log('pause'),
          onResume: () => log('resume'),
          onCancel: () => Future(() => log('cancel')),
        );
        final subscription = controller.stream.listen(log);
        controller.add(1);
        subscription
          ..pause()
          ..pause()
          ..resume();
        expect(controller.isPaused, isTrue);
        Timer.run(() {
          log('timer');
          subscription.resume();
          Timer.run(() => subscription.cancel().then((_) => log('canceled')));
        });
      }),
      ['pause', 'timer', 1, 'resume', 'cancel', 'canceled'],
    );
  });

  test('a synchronous controller delivers before add returns', () {
    expect(
      run((log) {
        final controller = StreamController<int>(sync: true);
        controller.stream.listen((v) {
          log(v);
          if (v == 1) controller.add(2);
          log('end $v');
        });
        controller.add(1);
        log('body');
      }),
      [1, 'end 1', 'body', 2, 'end 2'],
    );
  });
}

void _added() {
  test('addStream forwards a stream and then opens again', () {
    expect(
      run((log) {
        final controller = StreamController<int>();
        controller.stream.listen(log, onError: log, onDone: () => log('done'));
        controller.addStream(Stream.fromIterable([1, 2])).then((_) {
          controller
            ..add(3)
            ..close();
        });
        expect(() => controller.add(0), throwsStateError);
      }),
      [1, 2, 3, 'done'],
    );
  });

  test('each listener of a multi-stream has its own controller', () {
    var count = 0;
    final stream = Stream<int>.multi((controller) {
      controller
        ..add(count++)
        ..close();
    });
    expect(
      [...events(() => stream), ...events(() => stream)],
      [0, 'done', 1, 'done'],
    );
  });
}

void _broadcasts() {
  test('an event reaches those who listen when it comes', () {
    final others = <int>[];
    expect(
      run((log) {
        final controller = StreamController<int>.broadcast(
          onListen: () => log('listen'),
          onCancel: () => log('cancel'),
        )..add(0);
        final first = controller.stream.listen((v) => log('a$v'));
        controller.add(1);
        final second = controller.stream.listen(others.add);
        controller.add(2);
        Timer.run(() {
          first.cancel();
          second.cancel();
          controller.stream.listen(null, onDone: () => log('done'));
          controller.close().then((_) => log('closed'));
        });
      }),
      ['listen', 'a1', 'a2', 'cancel', 'listen', 'cancel', 'done', 'closed'],
    );
  });

  test('a paused listener keeps its events, the others go on', () {
    expect(
      run((log) {
        final controller = StreamController<int>.broadcast();
        final slow = controller.stream.listen((v) => log('slow $v'))..pause();
        controller.stream.listen(log);
        controller
          ..add(1)
          ..close();
        Timer.run(slow.resume);
      }),
      [1, 'slow 1'],
    );
  });

  test('cannot send while it sends', () {
    final controller = StreamController<int>.broadcast(sync: true);
    controller.stream.listen(
      (_) => expect(() => controller.add(2), throwsStateError),
    );
    controller.add(1);
    expect(() => controller.onPause, throwsUnsupportedError);
  });

  test('asBroadcastStream shares one subscription', () {
    expect(
      run((log) {
        final source = StreamController<int>(onListen: () => log('listen'));
        final shared = source.stream.asBroadcastStream(
          onCancel: (subscription) {
            log('idle');
            subscription.cancel();
          },
        );
        shared.first.then((v) => log('first $v'));
        shared.take(2).listen(log);
        source
          ..add(1)
          ..add(2)
          ..add(3);
      }),
      ['listen', 'first 1', 1, 2, 'idle'],
    );
  });
}

void _derived() {
  test('asyncMap converts an event of a broadcast stream once', () {
    expect(
      run((log) {
        final source = StreamController<int>.broadcast(
          onCancel: () => log('idle'),
        );
        final mapped = source.stream.asyncMap((x) {
          log('convert');
          return -x;
        });
        mapped.first.then(log);
        mapped.first.then(log);
        source.add(1);
      }),
      ['convert', -1, -1, 'idle'],
    );
  });

  test('a stream of no events ends after listen returns', () {
    expect(
      run((log) {
        Stream.value(1).take(0).listen(log, onDone: () => log('done'));
        log('listening');
      }),
      ['listening', 'done'],
    );
  });
}

void _abandoned() {
  test('hears once that nobody listens, even if it closes then', () {
    expect(
      run((log) {
        late final StreamController<int> controller;
        controller = StreamController.broadcast(
          onCancel: () {
            log('cancel');
            controller.close();
          },
        );
        controller.stream.listen(null).cancel();
      }),
      ['cancel'],
    );
  });
}

/// A done event waits for the end of its source only if that takes time.
void _ends() {
  List<Object?> seen(
    StreamController<int> Function(void Function(Object?)) make,
  ) => run((log) {
    make(log)
      ..stream.listen(log, onDone: () => log('done'))
      ..close();
    scheduleMicrotask(() => scheduleMicrotask(() => log('later')));
  });

  test('a done event comes right after onCancel', () {
    expect(seen((log) => StreamController(onCancel: () => log('canceled'))), [
      'canceled',
      'done',
      'later',
    ]);
  });

  test('a cancellation gives what the future of onCancel does', () {
    expect(
      run((log) {
        for (final result in [Future.value(1), Future(() => 2)]) {
          final Future<Object?> canceled = StreamController<int>(
            onCancel: () => result,
          ).stream.listen(null).cancel();
          canceled.then(log);
        }
      }),
      [1, 2],
    );
  });

  test('a done event waits for the future of onCancel', () {
    expect(
      seen(
        (log) => StreamController(
          onCancel: () =>
              Future<void>.delayed(Duration.zero).then((_) => log('canceled')),
        ),
      ),
      ['later', 'canceled', 'done'],
    );
  });
}

/// What becomes of the error of [StreamController.onCancel].
void _failedCancels() {
  List<Object?> seen(
    void Function(StreamController<int> source, void Function(Object?) log)
    body,
  ) => run((log) {
    runZonedGuarded(() {
      final source = StreamController<int>(onCancel: () => throw 'cancel');
      body(source..add(1), log);
    }, (error, _) => log('uncaught $error'));
  });

  test('goes to who cancels, or else to the zone', () {
    expect(
      seen((source, log) => source.stream.listen(log).cancel().catchError(log)),
      ['cancel'],
    );
    expect(seen((source, log) => source.stream.listen(log).cancel()), [
      'uncaught cancel',
    ]);
  });

  test('is uncaught where the subscription cancels itself', () {
    expect(seen((source, log) => source.stream.first.then(log)), [
      1,
      'uncaught cancel',
    ]);
    expect(
      seen((source, log) {
        source.addError('event');
        source.stream
            .listen(log)
            .asFuture<void>()
            .catchError((Object error) => log('caught $error'));
      }),
      [1, 'caught event', 'uncaught cancel'],
    );
    // Both the subscription and its future cancel it here, for one error. What
    // `onCancel` schedules belongs to the zone too.
    expect(
      run((log) {
        runZonedGuarded(() {
          StreamController<int>(onCancel: () => Future<void>.error('cancel'))
            ..addError('event')
            ..stream
                .listen(log, cancelOnError: true)
                .asFuture<void>()
                .catchError((Object error) => log('caught $error'));
        }, (error, _) => log('uncaught $error'));
      }),
      ['caught event', 'uncaught cancel'],
    );
    expect(
      seen((source, log) {
        source.close();
        source.stream.listen(log, onDone: () => log('done'));
      }),
      [1, 'done', 'uncaught cancel'],
    );
  });

  test('is not an error of addStream', () {
    expect(
      seen((source, log) {
        final controller = StreamController<int>();
        late final StreamSubscription<int> subscription;
        subscription = controller.stream.listen(
          (_) => subscription.cancel().catchError(log),
        );
        controller
          ..addStream(source.stream).then((_) => log('added'))
          ..done.then((_) => log('done'));
      }),
      ['cancel', 'added', 'done'],
    );
  });
}

void _subscriptions() {
  test('pause with a signal resumes when it completes', () {
    expect(
      run((log) {
        Stream.fromIterable([1, 2]).listen(log).pause(Future(() => log('go')));
      }),
      ['go', 1, 2],
    );
  });

  test('cancelOnError ends at the first error', () {
    final controller = StreamController<int>()
      ..add(1)
      ..addError('x')
      ..add(2);
    expect(
      run(
        (log) =>
            controller.stream.listen(log, onError: log, cancelOnError: true),
      ),
      [1, 'x'],
    );
  });

  test('an error does not come after a second cancellation', () {
    for (final isCanceled in [false, true]) {
      expect(
        run((log) {
          final controller = StreamController<int>(
            onCancel: () => Future<void>.delayed(Duration(milliseconds: 1)),
          );
          final subscription = controller.stream.listen(
            log,
            onError: log,
            cancelOnError: true,
          );
          controller.addError('x');
          if (!isCanceled) return;
          Timer.run(() => subscription.cancel().then((_) => log('canceled')));
        }),
        [isCanceled ? 'canceled' : 'x'],
      );
    }
  });

  test('asFuture ends with the done event or an error', () {
    expect(result(() => Stream.value(1).listen(null).asFuture<int>(5)), 5);
    expect(result(() => Stream<int>.error('x').listen(null).asFuture<int>(5)), [
      'x',
    ]);
    expect(
      () => Stream.value(1).listen(null).asFuture<int>(),
      throwsA(isA<TypeError>()),
    );
    runEventLoop();
  });

  test('an error without a handler is uncaught', () {
    expect(() => run((_) => Stream<int>.error('x').listen(null)), throwsA('x'));
  });

  test('a stream iterator asks for one event at a time', () {
    expect(
      run((log) {
        final iterator = StreamIterator(Stream.fromIterable([1, 2]));
        void next(bool hasNext) {
          log(hasNext ? iterator.current : 'end');
          if (hasNext) iterator.moveNext().then(next);
        }

        iterator.moveNext().then(next);
        expect(iterator.moveNext, throwsStateError);
      }),
      [1, 2, 'end'],
    );
  });
}
