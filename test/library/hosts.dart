import 'dart:ffi';
import 'dart:isolate';

import 'package:dartc/interop.dart';

typedef _Callback = Pointer<NativeFunction<Int64 Function(Int64)>>;

int _calls = 0;
int _heard = 0;
final _kept = <Object>[];

/// Counts the calls that the variables of this isolate have seen.
@Export<Int64 Function()>()
int next() {
  _kept.add('call ${++_calls}');
  return _calls;
}

/// Calls C from a frame of Dart that has a list.
@Export<Int64 Function(_Callback, Int64)>()
int through(_Callback callback, int value) {
  final list = [value, _calls];
  return callback.asFunction<int Function(int)>()(value) + list.length - 2;
}

@Export<Void Function()>()
void leave() => Isolate.exit();

final class _Held implements Finalizable;

/// Has C hear of the end of this isolate.
@Export<Void Function(Pointer<NativeFinalizerFunction>, Pointer<Void>)>()
void hold(Pointer<NativeFinalizerFunction> ended, Pointer<Void> token) {
  final held = _Held();
  final finalizer = NativeFinalizer(ended)..attach(held, token);
  _kept.addAll([held, finalizer]);
}

void _work((SendPort, int) start) {
  final (port, address) = start;
  final callback = _Callback.fromAddress(address)
      .asFunction<int Function(int)>();
  port.send(_calls);
  // C calls `next` in here, on this thread.
  while (callback(_calls) != 0) {}
}

/// Starts a worker that goes on until [callback] gives zero, and returns.
@Export<Void Function(_Callback)>()
void work(_Callback callback) {
  final inbox = RawReceivePort((Object? _) => _heard++)
    ..keepIsolateAlive = false;
  _kept.add(inbox);
  Isolate.spawn(_work, (inbox.sendPort, callback.address));
}

/// How many workers this isolate has heard of, once it is called again.
@Export<Int64 Function()>()
int heard() {
  Future(() {});
  return _heard;
}

/// Waits for a worker that gives what it counts.
@Export<Void Function(Pointer<Int64>)>()
void ask(Pointer<Int64> result) =>
    Isolate.run(next).then((value) => result.value = value * 10 + _calls);

@Export<_Callback Function()>()
_Callback callback() {
  final local = NativeCallable<Int64 Function(Int64)>.isolateLocal(
    (int value) => value + _calls,
    exceptionalReturn: -1,
  )..keepIsolateAlive = false;
  _kept.add(local);
  return local.nativeFunction;
}
