import 'dart:async';
import 'dart:ffi';

typedef Notice = Void Function(Int32);

final results = <String>[];

String get zone => '${Zone.current[#name]}';

T within<T>(String name, T Function() body) =>
    runZoned(body, zoneValues: {#name: name});

int look(int n) {
  results.add('call $n in $zone');
  return n;
}

void main() async {
  // C calls these while Dart waits, so they run where C was called.
  final local = within(
    'created',
    () => NativeCallable<Int32 Function(Int32)>.isolateLocal(
      look,
      exceptionalReturn: 0,
    ),
  );
  final fixed = within(
    'created',
    () => Pointer.fromFunction<Int32 Function(Int32)>(look, 0),
  );
  within('called', () {
    local.nativeFunction.asFunction<int Function(int)>()(1);
    fixed.asFunction<int Function(int)>()(2);
  });
  local.close();

  // This one runs later, in the zone that made it.
  final errors = StreamController<Object>();
  late final NativeCallable<Notice> listener;
  runZonedGuarded(
    () {
      listener = NativeCallable<Notice>.listener((int n) {
        results.add('message $n in $zone');
        scheduleMicrotask(() => results.add('after $n in $zone'));
        if (n.isOdd) throw StateError('$n');
      });
    },
    (error, _) => errors.add(error),
    zoneValues: {#name: 'created'},
  );
  within('called', () {
    final send = listener.nativeFunction.asFunction<void Function(int)>();
    for (var n = 3; n < 6; n++) {
      send(n);
    }
  });
  results.add('sent');
  await for (final error in errors.stream) {
    results.add('caught $error');
    if (error case StateError(message: '5')) break;
  }
  listener.close();
  results.forEach(print);
}
