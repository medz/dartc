// Functions of C that programs make.
import 'dart:_heap/layout.dart' show CallBlock, Callbacks;
import 'dart:collection' show Queue;
import 'dart:_heap/machine.dart' show load64, store64, store8;
import 'dart:_heap/objects.dart'
    show
        callbacks,
        registerCallback,
        registerEvents,
        releaseCallback,
        takePosted,
        waitPosted;
import 'dart:_internal' show EventSource, isFirstIsolate;

/// Does what such a function does, given where the block of the call is, and
/// what is passed on the stack.
typedef _Callback = void Function(int block, int stack);

/// Only this isolate holds the Dart closures for its native entries.
final class _Entry(
  final _Callback call,
  final _Callback? keep,
  final _Callback? forget,
  final int stackBytes,
  final bool isLater,
) {
  bool closed = false;
}

/// Makes a function that does what [callback] does, for which [stackBytes] are
/// on the stack, perhaps later. Gives its address.
int _makeCallback(
  _Callback callback,
  int stackBytes,
  bool isLater, [
  _Callback? keeper,
  _Callback? forgetter,
]) {
  final info =
      (isLater ? 1 << Callbacks.listenerBit : 0) |
      (keeper != null ? 1 << Callbacks.handlesBit : 0) |
      stackBytes;
  final slot = registerCallback(info);
  if (slot < 0) throw OutOfMemoryError();
  _posted.entries[slot] = _Entry(
    callback,
    keeper,
    forgetter,
    stackBytes,
    isLater,
  );
  return callbacks() + slot * Callbacks.entryBytes;
}

void _forgetCallback(int address) {
  final slot = (address - callbacks()) ~/ Callbacks.entryBytes;
  final entry = _posted.entries[slot]!;
  releaseCallback(slot);
  // Calls posted before the close retain this entry even if the slot is reused.
  if (entry.isLater) _posted.happened;
  entry.closed = true;
  _posted.entries.remove(slot);
}

/// Does what the function in [slot] does, given the block of the call and
/// what is on the stack. A slot below 0 tells of `-1 - slot`, which is done
/// later and whose handles are kept now.
void _runCallback(int slot, int block, int stack) {
  if (slot < 0) return _postKeeping(-1 - slot, block, stack);
  _posted.entries[slot]!.call(block, stack);
}

/// Has the call of the function in [slot], which is done later, done once the
/// handles that it takes are kept, as `Dart_PostCObject` would for its other
/// arguments. The layout is that of calls that C has done later.
void _postKeeping(int slot, int block, int stack) {
  final entry = _posted.entries[slot]!;
  final stackBytes = entry.stackBytes;
  final posted = _mallocBytes(
    Callbacks.postedBlock + CallBlock.stack + stackBytes,
  ).address;
  if (posted == 0) throw OutOfMemoryError();
  store64(posted + Callbacks.postedSlot, slot);
  final copy = posted + Callbacks.postedBlock;
  _copyBytes(copy, block, CallBlock.stack);
  _copyBytes(copy + CallBlock.stack, stack, stackBytes);
  entry.keep!(copy, copy + CallBlock.stack);
  _posted.keep(posted);
}

/// Calls from C that are done later.
final class _Posted implements EventSource {
  final Map<int, _Entry> entries = {};

  /// How many functions are there that could be called.
  int open = 0;

  bool get keepsAlive => open > 0;

  /// The addresses of those that have come, the first ones first.
  final Queue<(int, _Entry)> _come = Queue();

  void _add(int posted) =>
      _come.add((posted, entries[load64(posted + Callbacks.postedSlot)]!));

  /// Has the call at [posted], which this isolate made, done.
  void keep(int posted) {
    happened;
    _add(posted);
  }

  int get happened {
    for (var next = takePosted(); next != 0; next = takePosted()) {
      _add(next);
    }
    return _come.length;
  }

  bool runOne() {
    if (_come.isEmpty) return false;
    final (posted, entry) = _come.removeFirst();
    final block = posted + Callbacks.postedBlock;
    // Handles kept for a closed listener are still released.
    final run = entry.closed ? entry.forget : entry.call;
    run?.call(block, block + CallBlock.stack);
    _freeBytes(Pointer<Never>._(posted));
    return true;
  }

  void wait(int microseconds) => waitPosted(microseconds);

  void end() {
    // A native library can run the first isolate's event loop more than once.
    if (isFirstIsolate) return;
    for (final MapEntry(key: slot, value: entry) in entries.entries) {
      releaseCallback(slot);
      entry.closed = true;
    }
    happened;
    entries.clear();
    while (runOne()) {}
  }
}

final _Posted _posted = _registerPosted();

_Posted _registerPosted() {
  final source = _Posted();
  registerEvents(source);
  return source;
}

/// The function [callback] of C, for `Pointer.fromFunction`.
int _staticCallback(_Callback callback, int stackBytes) =>
    _makeCallback(callback, stackBytes, false);

NativeCallable<T> _localCallable<T extends Function>(
  _Callback callback,
  int stackBytes,
) {
  final address = _makeCallback(callback, stackBytes, false);
  _posted.open++;
  return _NativeCallableIsolateLocal<T>(Pointer<Never>._(address));
}

NativeCallable<T> _listeningCallable<T extends Function>(
  _Callback callback,
  int stackBytes,
  _Callback? keeper,
  _Callback? forgetter,
) {
  final guarded = Zone.current.bindBinaryCallbackGuarded(callback);
  final address = _makeCallback(
    (block, stack) => guarded(block, stack),
    stackBytes,
    true,
    keeper,
    forgetter,
  );
  _posted.open++;
  return _Listener<T>(Pointer<Never>._(address));
}

final class _Listener<T extends Function> extends _NativeCallableBase<T> {
  bool _isKeeping = true;

  _Listener(super._pointer);

  @override
  void _close() {
    _keepIsolateAlive = false;
  }

  @override
  void set _keepIsolateAlive(bool value) {
    if (_isKeeping == value) return;
    _isKeeping = value;
    _updateNativeCallableKeepIsolateAliveCounter(value ? 1 : -1);
  }

  @override
  bool get _keepIsolateAlive => _isKeeping;
}

@patch
void _deleteNativeCallable<NS extends NativeFunction>(Pointer<NS> pointer) =>
    _forgetCallback(pointer._address);

@patch
void _updateNativeCallableKeepIsolateAliveCounter<NS extends NativeFunction>(
  int delta,
) {
  _posted.open += delta;
}

@Native<Int64 Function(Int32, Int64, Int64)>(symbol: 'write')
external int _writeError(int file, int address, int count);

@Native<Int64 Function(Int64)>(symbol: 'malloc')
external int _allocateText(int bytes);

@Native<Void Function()>(symbol: 'abort')
external void _abortProgram();

/// What `NativeCallable.isolateGroupBound` does, once its arguments are
/// there. The official stable runtime has it only as an experiment, and ends
/// the program with this error, as here.
Never _groupBoundCallable() {
  const message =
      'Encountered shared data api when functionality is disabled. '
      'Pass --experimental-shared-data\n';
  final text = _allocateText(message.length);
  for (var i = 0; i < message.length; i++) {
    store8(text + i, message.codeUnitAt(i));
  }
  _writeError(2, text, message.length);
  _abortProgram();
  throw StateError('aborted');
}
