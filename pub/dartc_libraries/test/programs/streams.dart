import 'dart:async';

void main() {
  final seen = <int>[], zones = <Object?>[];
  _readAll(seen);
  runZoned(() => _values(zones).listen((_) {}), zoneValues: {#name: 'own'});
  // Every microtask is done by then.
  Timer.run(() {
    assert(seen.length == 5 && seen.indexed.every((e) => e.$1 == e.$2));
    assert(zones.length == 4 && zones.every((zone) => zone == 'own'));
  });
}

Future<void> _readAll(List<int> seen) async {
  await for (final value in _Eager()) {
    seen.add(value);
    await null;
  }
  seen.add(4);
}

/// Adds the value of its zone each time that it goes on.
Stream<int> _values(List<Object?> zones) async* {
  zones.add(Zone.current[#name]);
  yield 1;
  zones.add(Zone.current[#name]);
  await null;
  zones.add(Zone.current[#name]);
  yield 2;
  zones.add(Zone.current[#name]);
}

/// Gives the numbers below four, each as soon as it is resumed.
final class _Eager() extends Stream<int> {
  @override
  StreamSubscription<int> listen(
    void Function(int event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _EagerSubscription(onData!, onDone!);
}

final class _EagerSubscription(
  final void Function(int event) _onData,
  final void Function() _onDone,
) implements StreamSubscription<int> {
  this {
    scheduleMicrotask(resume);
  }

  var _next = 0;

  @override
  var isPaused = false;

  @override
  void pause([Future<void>? resumeSignal]) => isPaused = true;

  @override
  void resume() {
    isPaused = false;
    _next < 4 ? _onData(_next++) : _onDone();
  }

  @override
  Future<void> cancel() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
