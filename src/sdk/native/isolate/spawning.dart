// Isolates other than the first, each on a thread of its own with a copy of
// the data that each isolate has, and so a heap of its own.
import 'dart:_heap/collector.dart' show releaseHeap;
import 'dart:_heap/objects.dart'
    show endEvents, isolateEntry, newIsolate, runEvents;
import 'dart:_heap/program.dart' show beforeEnd, calledName;
import 'dart:_heap/machine.dart' show frameAddress, load64, store64;
import 'dart:_internal' show EventOrder, isFirstIsolate;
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

// What an isolate starts with: where its data is, the copy of what it is to do,
// its inbox, and the inbox and number of the port that it tells it is ready.
const _startData = 0, _startCopy = 8, _startInbox = 16;
const _readyInbox = 24, _readyNumber = 32, _startBytes = 40;

/// Bytes for the attributes of a thread and for a set of signals on any
/// system, and of a stack.
const _attributeBytes = 128, _signalBytes = 128, _stackBytes = 8 << 20;

/// Starts an isolate that sends [ready] its control port and capabilities, then
/// calls [entryPoint] with [message].
void _spawn(
  _SendPortImpl ready,
  Function entryPoint,
  Object? message,
  String? debugName,
  List<Object?> settings,
) {
  final name = debugName ?? calledName(entryPoint);
  final start = _allocate(_startBytes);
  if (start == 0) throw _unableToSpawn('out of memory');
  for (var at = 0; at < _startBytes; at += 8) {
    store64(start + at, 0);
  }
  store64(start + _readyInbox, ready._inbox);
  store64(start + _readyNumber, ready._number);
  try {
    final copy = _encode([entryPoint, message, name, ...settings]);
    store64(start + _startCopy, copy);
    final data = newIsolate();
    if (data == 0) throw _unableToSpawn('out of memory');
    store64(start + _startData, data);
    store64(start + _startInbox, _newInbox(name));
    _startThread(start);
  } catch (_) {
    _forgetStart(start);
    rethrow;
  }
}

/// Frees what [start] has, for an isolate that did not start.
void _forgetStart(int start) {
  final copy = load64(start + _startCopy), inbox = load64(start + _startInbox);
  if (copy != 0) _freeCopy(copy);
  if (inbox != 0) {
    _closeInbox(inbox);
    _free(inbox);
  }
  _free(load64(start + _startData));
  _free(start);
}

/// Runs the isolate at [start] on a thread of its own.
void _startThread(int start) {
  // The attributes, the thread, all signals, and those blocked here.
  final attributes = _allocate(_attributeBytes + 8 + 2 * _signalBytes);
  if (attributes == 0) throw _unableToSpawn('out of memory');
  final thread = attributes + _attributeBytes, all = thread + 8;
  final blocked = all + _signalBytes;
  _initAttributes(attributes);
  _setStackSize(attributes, _stackBytes);
  // Signals come to the thread of the first isolate only, which can then wait
  // for them, as `signalfd` needs them blocked in all other threads.
  _fillSignals(all);
  _maskSignals(_setMask, all, blocked);
  final result = _createThread(thread, attributes, isolateEntry(), start);
  _maskSignals(_setMask, blocked, 0);
  if (result == 0) _detachThread(load64(thread));
  _destroyAttributes(attributes);
  _free(attributes);
  if (result != 0) throw _unableToSpawn('error $result');
}

/// What the parent is told when the isolate cannot make what it is given, as
/// the official runtime tells it.
const _undecoded =
    'Failed to deserialize the passed arguments to the new isolate.';

IsolateSpawnException _unableToSpawn(String why) =>
    IsolateSpawnException('Unable to spawn isolate: $why');

/// The name of this isolate.
String _isolateName = 'main';

/// Runs an isolate other than the first, given where it [start]s. Then it
/// gives back what it has.
void _runSpawned(int start) {
  isFirstIsolate = false;
  _spawnedFrame = frameAddress();
  _givenInbox = load64(start + _startInbox);
  var isReady = false;
  try {
    final copy = _decode(load64(start + _startCopy)) as List<Object?>;
    final [
      entryPoint as Function,
      message,
      name as String,
      paused as bool,
      errorsAreFatal as bool,
      onExit as SendPort?,
      onError as SendPort?,
    ] = copy;
    _isolateName = name;
    _errorsAreFatal = errorsAreFatal;
    if (onExit != null) _exitListeners.add((onExit, null));
    if (onError != null) _errorListeners.add(onError);
    final current = Isolate.current;
    if (paused) {
      _pauses.add(current.pauseCapability!);
      EventOrder.isPaused = true;
    }
    _send(load64(start + _readyInbox), load64(start + _readyNumber), [
      current.controlPort,
      [current.pauseCapability, current.terminateCapability],
    ]);
    isReady = true;
    // Like the official runtime, it starts with a message to itself.
    final port = RawReceivePort();
    port.handler = (_) {
      port.close();
      entryPoint(message);
    };
    port.sendPort.send(null);
    runEvents();
  } on _Termination {
    // It was killed or left, and ends like it does otherwise.
    endEvents();
  } catch (error, trace) {
    if (isReady) {
      _reportFatal(error, trace);
    } else {
      _send(
        load64(start + _readyInbox),
        load64(start + _readyNumber),
        _undecoded,
      );
    }
    endEvents();
  }
  beforeEnd();
  // Those told that it ended find it ended.
  _Inbox.current.close();
  _tellExit();
  releaseHeap();
}

/// What the isolate that [readyPort] is for tells about itself.
Future<Isolate> _spawnCommon(RawReceivePort readyPort) {
  final completer = Completer<Isolate>.sync();
  readyPort.handler = (readyMessage) {
    readyPort.close();
    switch (readyMessage) {
      case [SendPort controlPort, List capabilities]:
        completer.complete(
          Isolate(
            controlPort,
            pauseCapability: capabilities[0],
            terminateCapability: capabilities[1],
          ),
        );
      case String why:
        completer.completeError(_unableToSpawn(why));
    }
  };
  return completer.future;
}
