import 'dart:async';

import 'package:test/test.dart';

import '../../support/async.dart';

void main() {
  group('zones', _zones);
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
