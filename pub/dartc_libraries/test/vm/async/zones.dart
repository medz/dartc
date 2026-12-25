import 'dart:async';

import 'package:test/test.dart';

import '../../support/async.dart';

void main() {
  group('zones', _zones);
  group('callbacks', _callbacks);
  group('specifications', _specifications);
}

void _zones() {
  test('callbacks run where they were registered', () {
    expect(
      run((log) {
        late final Future<int> future;
        runZoned(() {
          future = Future(() => Zone.current[#name] as int);
          Timer.run(() => log(Zone.current[#name]));
        }, zoneValues: {#name: 1});
        runZoned(
          () => future.then((v) => log((v, Zone.current[#name]))),
          zoneValues: {#name: 2},
        );
        expect(Zone.current, same(Zone.root));
      }),
      [(1, 2), 1],
    );
  });

  test('errors reach the handler of their own zone', () {
    expect(
      run((log) {
        runZonedGuarded(() {
          Future<int>.error('a');
          scheduleMicrotask(() => throw 'b');
          Timer.run(() => throw 'c');
          throw 'd';
        }, (error, _) => log(error));
      }),
      ['d', 'a', 'b', 'c'],
    );
  });

  test('an error of what a callback returns stays in its error zone', () {
    expect(
      run((log) {
        void hear(Future<void> future) =>
            future.then((_) => log('no error'), onError: log);
        runZonedGuarded(() {
          final done = Future<void>.value();
          hear(done.whenComplete(() => Future.error('a')));
          hear(done.whenComplete(() => _Foreign(Future.error('b'))));
          hear(done.then((_) => _Foreign(Future.error('c'))));
        }, (error, _) => log('zone $error'));
      }),
      unorderedEquals(['a', 'b', 'c']),
    );
  });

  test('what a handler throws reaches the zone around it', () {
    expect(
      run((log) {
        runZonedGuarded(() {
          runZonedGuarded(
            () => Timer.run(() => throw 'a'),
            (error, _) => throw '$error and b',
          );
        }, (error, _) => log(error));
      }),
      ['a and b'],
    );
  });

  test('an error does not cross into another error zone', () {
    expect(
      run((log) {
        late final Future<int> inner;
        runZonedGuarded(() {
          inner = Future<int>.error('x');
        }, (error, _) => log('zone $error'));
        inner.catchError((_) {
          log('outside');
          return 0;
        });
      }),
      ['zone x'],
    );
  });
}

/// What a zone with [handlers] sees of callbacks that throw, given to the zone
/// itself and then to the functions for the current zone.
List<Object?> _runs(ZoneSpecification handlers) {
  final seen = <Object?>[];
  final zone = Zone.current
      .fork(
        specification: ZoneSpecification(
          run: <R>(self, parent, zone, action) {
            seen.add('run');
            return parent.run(zone, action);
          },
          runUnary: <R, T>(self, parent, zone, action, argument) {
            seen.add('unary');
            return parent.runUnary(zone, action, argument);
          },
          handleUncaughtError: (self, parent, zone, error, trace) =>
              seen.add(error),
        ),
      )
      .fork(specification: handlers);
  void work() {
    seen.add(identical(Zone.current, zone));
    throw 'x';
  }

  void tick(Timer timer) {
    timer.cancel();
    work();
  }

  run((_) => zone.scheduleMicrotask(work));
  run((_) => zone.createTimer(Duration.zero, work));
  run((_) => zone.createPeriodicTimer(Duration.zero, tick));
  seen.add('current');
  run((_) => zone.runGuarded(() => scheduleMicrotask(work)));
  run((_) => zone.runGuarded(() => Timer(Duration.zero, work)));
  run((_) => zone.runGuarded(() => Timer.periodic(Duration.zero, tick)));
  return seen;
}

void _callbacks() {
  const once = [
    ...['run', true, 'x', 'run', true, 'x', 'unary', true, 'x', 'current'],
    ...['run', 'run', true, 'x', 'run', 'run', true, 'x'],
    ...['run', 'unary', true, 'x'],
  ];
  final forwards = ZoneSpecification(
    scheduleMicrotask: (self, parent, zone, f) =>
        parent.scheduleMicrotask(zone, f),
    createTimer: (self, parent, zone, duration, f) =>
        parent.createTimer(zone, duration, f),
    createPeriodicTimer: (self, parent, zone, duration, f) =>
        parent.createPeriodicTimer(zone, duration, f),
  );

  test('a zone runs each callback once, also after a handler', () {
    expect(_runs(const ZoneSpecification()), once);
    expect(_runs(forwards), once);
  });

  test('a handler can call what it gets from anywhere', () {
    final seen = <Object?>[], waiting = <void Function()>[];
    runZonedGuarded(
      () {
        void work() {
          seen.add(Zone.current[#name]);
          throw 'x';
        }

        scheduleMicrotask(work);
        Timer.run(work);
        // This one is called in the zone itself.
        waiting.removeLast()();
      },
      (error, _) => seen.add(error),
      zoneValues: {#name: 'here'},
      zoneSpecification: ZoneSpecification(
        scheduleMicrotask: (self, parent, zone, f) => waiting.add(f),
        createTimer: (self, parent, zone, duration, f) {
          waiting.add(f);
          return parent.createTimer(zone, duration, () {});
        },
      ),
    );
    waiting.single();
    expect(seen, ['here', 'x', 'here', 'x']);
  });
}

void _specifications() {
  test('a specification sees each operation and can delegate it', () {
    final seen = <String>[];
    final specification = ZoneSpecification(
      print: (self, parent, zone, line) => seen.add(line),
      scheduleMicrotask: (self, parent, zone, f) {
        seen.add('microtask');
        parent.scheduleMicrotask(zone, f);
      },
      createTimer: (self, parent, zone, duration, f) {
        seen.add('timer');
        return parent.createTimer(zone, duration, f);
      },
      registerUnaryCallback: <R, T>(self, parent, zone, f) {
        seen.add('register');
        return parent.registerUnaryCallback(zone, f);
      },
      errorCallback: (self, parent, zone, error, trace) =>
          AsyncError('replaced $error', trace),
    );
    run((_) {
      runZoned(() {
        Zone.current.print('line');
        Timer.run(() {});
        final completer = Completer<int>();
        completer.future.then((_) {}, onError: (Object e) => seen.add('$e'));
        completer.completeError('x');
      }, zoneSpecification: specification);
    });
    expect(seen, [
      'line',
      'timer',
      'register',
      'register',
      'microtask',
      'replaced x',
    ]);
  });

  test('fork nests, and values come from the nearest zone', () {
    final outer = Zone.current.fork(zoneValues: {1: 'a', 2: 'b'});
    final inner = outer.fork(zoneValues: {2: null});
    expect((inner[1], inner[2], inner[3]), ('a', null, null));
    expect(inner.parent, same(outer));
    expect(inner.inSameErrorZone(Zone.root), isTrue);
  });
}

/// A future that the libraries did not make.
final class _Foreign(final Future<void> _future) implements Future<void> {
  @override
  Future<R> then<R>(FutureOr<R> Function(void) onValue, {Function? onError}) =>
      _future.then(onValue, onError: onError);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
