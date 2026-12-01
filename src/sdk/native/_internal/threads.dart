import 'dart:_heap/machine.dart' show load64;
import 'dart:ffi' show Int32, Int64, Native;

@Native<Int32 Function(Int64)>(symbol: 'pthread_attr_init')
external int _initAttributes(int attributes);

@Native<Int32 Function(Int64, Int64)>(symbol: 'pthread_attr_setstacksize')
external int _setStackSize(int attributes, int bytes);

@Native<Int32 Function(Int64)>(symbol: 'pthread_attr_destroy')
external int _destroyAttributes(int attributes);

@Native<Int32 Function(Int64, Int64, Int64, Int64)>(symbol: 'pthread_create')
external int _createThread(int thread, int attributes, int start, int argument);

@Native<Int32 Function(Int64)>(symbol: 'pthread_detach')
external int _detachThread(int thread);

@Native<Int32 Function(Int64)>(symbol: 'sigfillset')
external int _fillSignals(int set);

@Native<Int32 Function(Int32, Int64, Int64)>(symbol: 'pthread_sigmask')
external int _maskSignals(int how, int set, int previous);

const _attributeBytes = 128, _signalBytes = 128;
const nativeThreadBytes = _attributeBytes + 8 + 2 * _signalBytes;

/// Creates a thread with [attributes] and detaches it on success.
int startDetachedThread(int thread, int attributes, int entry, int argument) {
  final result = _createThread(thread, attributes, entry, argument);
  if (result == 0) _detachThread(load64(thread));
  return result;
}

/// Starts a detached native thread. The caller owns [scratch], which has
/// [nativeThreadBytes] bytes. Only the first isolate can receive signals.
int startNativeThread(
  int scratch,
  int entry,
  int argument, [
  int stackBytes = 0,
]) {
  final thread = scratch + _attributeBytes, all = thread + 8;
  final blocked = all + _signalBytes;
  _initAttributes(scratch);
  if (stackBytes != 0) _setStackSize(scratch, stackBytes);
  _fillSignals(all);
  _maskSignals(_setMask, all, blocked);
  final result = startDetachedThread(thread, scratch, entry, argument);
  _maskSignals(_setMask, blocked, 0);
  _destroyAttributes(scratch);
  return result;
}
