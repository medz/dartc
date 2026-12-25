// ignore_for_file: null_argument_to_non_null_type
import 'dart:async';

import 'package:test/test.dart';

import '../../support/async.dart';

void main() {
  group('order', _order);
  group('timers', _timers);
  group('futures', _futures);
  group('completers', _completers);
  group('several', _several);
}

void _order() {
  test('every microtask runs before the next timer', () {
    expect(
      run((log) {
        Timer.run(() {
          log('timer 1');
          scheduleMicrotask(() => log('microtask 3'));
        });
        Timer.run(() => log('timer 2'));
        scheduleMicrotask(() {
          log('microtask 1');
          scheduleMicrotask(() => log('microtask 2'));
        });
        log('body');
      }),
      [
        'body',
        'microtask 1',
        'microtask 2',
        'timer 1',
        'microtask 3',
        'timer 2',
      ],
    );
  });

  test('timers go off by time and then by age, unless canceled', () {
    expect(
      run((log) {
        for (final ms in [5, 1, 3, 1, 4, 2]) {
          Timer(Duration(milliseconds: ms), () => log(ms));
        }
        late final Timer late_;
        Timer.run(() => late_.cancel());
        late_ = Timer(const Duration(milliseconds: 2), () => log('canceled'));
        expect(late_.isActive, isTrue);
      }),
      [1, 1, 2, 3, 4, 5],
    );
  });

  test('a listener that comes late still waits for a microtask', () {
    expect(
      run((log) {
        final done = Future.value(1)..then((_) => log('a'));
        scheduleMicrotask(() => log('b'));
        done.then((_) => log('c'));
        log('body');
      }),
      ['body', 'a', 'b', 'c'],
    );
  });
}

void _timers() {
  test('a periodic timer counts the periods that passed', () {
    // A loaded host may hold back any tick, so each is bounded from below only.
    void busy() {
      final since = Stopwatch()..start();
      while (since.elapsedMicroseconds < 4000) {}
    }

    final ticks = run((log) {
      var rings = 0;
      Timer.periodic(const Duration(milliseconds: 1), (timer) {
        log(timer.tick);
        if (++rings == 2) timer.cancel();
        busy();
      });
      busy();
    });
    final [first, second] = ticks.cast<int>();
    expect(first, greaterThanOrEqualTo(4));
    expect(second, greaterThanOrEqualTo(first + 4));
  });

  test('a periodic timer without a period lets others go off', () {
    expect(
      run((log) {
        final timer = Timer.periodic(Duration.zero, (timer) {
          log(timer.tick);
          if (timer.tick == 9) timer.cancel();
        });
        Timer.run(() {
          log('other');
          timer.cancel();
        });
      }),
      [1, 'other'],
    );
  });

  test('a periodic timer is active until it is canceled', () {
    final active = run((log) {
      Timer.periodic(const Duration(milliseconds: 1), (timer) {
        log(timer.isActive);
        timer.cancel();
        log(timer.isActive);
      });
    });
    expect(active, [true, false]);
  });
}

void _futures() {
  test('completes with the value or error of its computation', () {
    expect(result(() => Future(() => 1)), 1);
    expect(result(() => Future.microtask(() => Future.value(2))), 2);
    expect(result(() => Future<int>.sync(() => throw 'x')), ['x']);
    expect(result(() => Future<int>.error('x')), ['x']);
    expect(result(() => Future.delayed(Duration.zero, () => 3)), 3);
    expect(() => Future<int>.delayed(Duration.zero), throwsArgumentError);
    expect(result(() => Future.pause()), null);
    expect(() => Future<int>.value(null), throwsA(isA<TypeError>()));
  });

  test('then takes over the future that its callback returns', () {
    expect(result(() => Future.value(1).then((v) => Future(() => v + 1))), 2);
    expect(
      result(() => Future.value(1).then<int>((v) => Future<int>.error('x'))),
      ['x'],
    );
  });

  test('an error passes on until a handler accepts it', () {
    expect(
      result(
        () =>
            Future<int>.error('x')
                .then((v) => v + 1)
                .catchError((_) => 1, test: (e) => e == 'y')
                .catchError((Object e, StackTrace s) => e == 'x' ? 2 : 3),
      ),
      2,
    );
    expect(
      result(() => Future<int>.error('x').onError<String>((e, _) => e.length)),
      1,
    );
    expect(result(() => Future<int>.error(1).onError<String>((e, _) => 0)), [
      1,
    ]);
    // The result only has to fit the type that the call sees.
    final Future<num> wide = Future<int>.error('x');
    expect(result(() => wide.onError((_, _) => 2.5)), 2.5);
    int noArguments() => 1;
    // ignore: argument_type_not_assignable_to_error_handler
    expect(() => Future.value(1).catchError(noArguments), throwsArgumentError);
  });

  test('an error that a handler throws again keeps its trace', () {
    final trace = StackTrace.fromString('here');
    late StackTrace seen;
    run(
      (_) => Future<int>.error('x', trace)
          .catchError((Object e) => throw e)
          .catchError((Object e, StackTrace s) {
            seen = s;
            return 0;
          }),
    );
    expect(seen, same(trace));
  });

  test('whenComplete waits, and changes the result only by an error', () {
    expect(
      run((log) {
        Future.value(1)
            .whenComplete(() => Future(() => log('action')))
            .then(log);
      }),
      ['action', 1],
    );
    expect(result(() => Future<int>.error('x').whenComplete(() => 2)), ['x']);
    expect(result(() => Future.value(1).whenComplete(() => throw 'y')), ['y']);
  });
}

void _completers() {
  test('an error that nobody handles ends the program', () {
    expect(() => run((_) => Future<int>.error('x')), throwsA('x'));
    expect(() => run((_) => Future<int>.error('x').then((_) {})), throwsA('x'));
    expect(run((_) => Future<int>.error('x').ignore()), isEmpty);
  });

  test('a completer completes once', () {
    expect(
      run((log) {
        final completer = Completer<int>();
        completer.future.then(log);
        completer.complete(1);
        expect(completer.isCompleted, isTrue);
        expect(() => completer.complete(2), throwsStateError);
        expect(() => completer.completeError(2), throwsStateError);
        log('body');
      }),
      ['body', 1],
    );
    expect(
      run((log) {
        final completer = Completer<int>.sync();
        completer.future.then(log);
        completer.complete(1);
        log('body');
      }),
      [1, 'body'],
    );
    expect(() => Completer<int>().complete(null), throwsA(isA<TypeError>()));
  });

  test('timeout gives up on a slow future only', () {
    const limit = Duration(milliseconds: 1);
    Future<int> slow() => Future.delayed(limit * 5, () => 1);
    expect(result(() => slow().timeout(limit * 1000)), 1);
    expect(result(() => slow().timeout(limit, onTimeout: () => 2)), 2);
    expect(result(() => slow().timeout(limit)), [isA<TimeoutException>()]);
  });

  test('a long chain needs no stack', () {
    var chain = Future.value(0);
    for (var i = 0; i < 100000; i++) {
      chain = chain.then((v) => v + 1);
    }
    expect(result(() => chain), 100000);
  });
}

void _several() {
  Future<T> after<T>(int ms, T Function() value) =>
      Future.delayed(Duration(milliseconds: ms), value);

  test('wait keeps the order and reports the first error', () {
    expect(result(() => Future.wait([after(3, () => 1), after(1, () => 2)])), [
      1,
      2,
    ]);
    expect(result(() => Future.wait(<Future<int>>[])), isEmpty);
    expect(
      run((log) {
        Future.wait<int>([
          after(1, () => throw 'x'),
          after(3, () => 2),
          Future.value(1),
        ], cleanUp: log).catchError((Object e) {
          log(e);
          return <int>[];
        });
      }),
      [1, 2, 'x'],
    );
    expect(
      run((log) {
        Future.wait<int>(
          [after(1, () => throw 'x'), after(3, () => 2)],
          eagerError: true,
          cleanUp: log,
        ).catchError((Object e) {
          log(e);
          return <int>[];
        });
      }),
      ['x', 2],
    );
  });

  test('any takes the first', () {
    expect(result(() => Future.any([after(5, () => 1), after(1, () => 2)])), 2);
  });

  test('forEach and doWhile go on when an action is done', () {
    expect(
      run((log) {
        Future.forEach([
          1,
          2,
        ], (v) => after(1, () => log(v))).then((_) => log('done'));
      }),
      [1, 2, 'done'],
    );
    var count = 0;
    expect(
      result(() => Future.doWhile(() => ++count == 5 ? throw 'x' : true)),
      ['x'],
    );
    bool again() => ++count < 9 || (throw 'y');
    expect(result(() => Future.doWhile(() => after<bool>(1, again))), ['y']);
    expect(count, 9);
  });

  test('wait on a record gives every result', () {
    expect(result(() => (Future.value(1), after(1, () => 'a')).wait), (1, 'a'));
    final [error] = result(
      () => (
        Future<int>.value(1),
        Future<String>.error('x'),
        Future<int>.error('y'),
      ).wait,
    ) as List;
    expect(error, isA<ParallelWaitError<(int?, String?, int?), Object>>());
    expect((error as ParallelWaitError).values, (1, null, null));
    expect('$error', 'ParallelWaitError(2 errors): x');
    expect(result(() => [Future.value(1), after(1, () => 2)].wait), [1, 2]);
  });
}
