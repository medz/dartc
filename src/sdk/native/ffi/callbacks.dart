// Functions of C that programs make.
import 'dart:_heap/machine.dart' show load64, store64, store8;
import 'dart:_heap/objects.dart'
    show callbackInfo, callbacks, pause, registerEvents, takePosted, waitPosted;
import 'dart:_internal' show EventSource, isFirstIsolate;

/// Does what such a function does, given where the block of the call is, and
/// what is passed on the stack.
typedef _Callback = void Function(int block, int stack);

const _entryBytes = 8, _infoBytes = 8, _listenerBit = 32, _numberShift = 33;
const _handlesBit = 31;
const _mostCallbacks = 2048;
const _postedSlot = 8, _postedInfo = 16, _postedBlock = 24, _blockBytes = 208;

/// What each of them does, if it is there.
final List<_Callback?> _made = [];

/// What keeps the handles of each that is done later and takes handles, which
/// it gives up once it is done.
final List<_Callback?> _keepers = [];

/// What gives those handles up, for a call that is not done.
final List<_Callback?> _forgetters = [];

/// Those of the calls that have come, by where they are.
final Map<int, _Callback> _forgets = {};

/// The numbers of those that were there before, the first ones first.
final List<int> _free = [];
int _count = 0;

/// Makes a function that does what [callback] does, for which [stackBytes] are
/// on the stack, perhaps later. Gives its address.
int _makeCallback(
  _Callback callback,
  int stackBytes,
  bool isLater, [
  _Callback? keeper,
  _Callback? forgetter,
]) {
  // Their table is shared, and calls from C reach the first isolate only.
  if (!isFirstIsolate) {
    throw UnsupportedError(
      'Functions of C in isolates other than the first are not supported yet.',
    );
  }
  final int slot;
  if (_made.length < _mostCallbacks) {
    slot = _made.length;
    _made.add(callback);
    _keepers.add(keeper);
    _forgetters.add(forgetter);
  } else if (_free.isNotEmpty) {
    slot = _free.removeAt(0);
    _made[slot] = callback;
    _keepers[slot] = keeper;
    _forgetters[slot] = forgetter;
  } else {
    throw OutOfMemoryError();
  }
  final bit =
      (isLater ? 1 << _listenerBit : 0) |
      (keeper != null ? 1 << _handlesBit : 0);
  final number = _count++ << _numberShift;
  store64(callbackInfo() + slot * _infoBytes, number | bit | stackBytes);
  return callbacks() + slot * _entryBytes;
}

void _forgetCallback(int address) {
  final slot = (address - callbacks()) ~/ _entryBytes;
  _made[slot] = null;
  _keepers[slot] = null;
  _forgetters[slot] = null;
  _free.add(slot);
}

/// Does what the function in [slot] does, given the block of the call and
/// what is on the stack. A slot below 0 tells of `-1 - slot`, which is done
/// later and whose handles are kept now.
void _runCallback(int slot, int block, int stack) {
  if (slot < 0) return _postKeeping(-1 - slot, block, stack);
  final callback = _made[slot];
  if (callback != null) callback(block, stack);
}

/// Has the call of the function in [slot], which is done later, done once the
/// handles that it takes are kept, as `Dart_PostCObject` would for its other
/// arguments. The layout is that of calls that C has done later.
void _postKeeping(int slot, int block, int stack) {
  final info = load64(callbackInfo() + slot * _infoBytes);
  final stackBytes = info & (1 << _handlesBit) - 1;
  final posted = _mallocBytes(_postedBlock + _blockBytes + stackBytes).address;
  if (posted == 0) throw OutOfMemoryError();
  store64(posted + _postedSlot, slot);
  store64(posted + _postedInfo, info);
  final copy = posted + _postedBlock;
  _copyBytes(copy, block, _blockBytes);
  _copyBytes(copy + _blockBytes, stack, stackBytes);
  _keepers[slot]!(copy, copy + _blockBytes);
  _forgets[posted] = _forgetters[slot]!;
  _posted.keep(posted);
}

/// Calls from C that are done later.
class _Posted implements EventSource {
  /// How many functions are there that could be called.
  int open = 0;

  bool get keepsAlive => open > 0;

  /// The addresses of those that have come, the first ones first.
  final List<int> _come = [];

  /// Has the call at [posted], which this isolate made, done.
  void keep(int posted) {
    happened;
    _come.add(posted);
  }

  int get happened {
    for (var next = takePosted(); next != 0; next = takePosted()) {
      _come.add(next);
    }
    return _come.length;
  }

  bool runOne() {
    if (_come.isEmpty) return false;
    final posted = _come.removeAt(0);
    final slot = load64(posted + _postedSlot);
    // It could be another one by now.
    final info = load64(callbackInfo() + slot * _infoBytes);
    final block = posted + _postedBlock;
    // The handles kept for it go also when it is not done.
    final forget = _forgets.remove(posted);
    if (info == load64(posted + _postedInfo) && _made[slot] != null) {
      _runCallback(slot, block, block + _blockBytes);
    } else if (forget != null) {
      forget(block, block + _blockBytes);
    }
    _freeBytes(Pointer<Never>._(posted));
    return true;
  }

  void wait(int microseconds) => waitPosted(microseconds);

  void end() {}
}

final _Posted _posted = _registerPosted();

_Posted _registerPosted() {
  final source = isFirstIsolate ? _Posted() : _Elsewhere();
  registerEvents(source);
  return source;
}

/// What other isolates have of [_Posted]: calls from C reach the first isolate
/// only, so they neither take nor wait for those.
final class _Elsewhere extends _Posted {
  @override
  int get happened => 0;

  @override
  void wait(int microseconds) => pause(microseconds);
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
