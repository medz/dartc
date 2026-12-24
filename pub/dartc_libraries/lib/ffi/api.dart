part of 'ffi.dart';

// The functions of dart_api_dl.h. Each takes and gives words. One that needs
// objects does nothing and gives 0 on a thread that is in no isolate.

int _apiError(String text) => _newLocal(_ApiFailure(text));

_Failure? _failureOf(int handle) => switch (_read(handle)) {
  final _Failure failure => failure,
  _ => null,
};

int _isError(int handle) => _failureOf(handle) == null ? 0 : 1;

int _isApiError(int handle) => switch (_failureOf(handle)) {
  _ApiFailure(isCompilation: false) => 1,
  _ => 0,
};

int _isCompilationError(int handle) => switch (_failureOf(handle)) {
  _ApiFailure(isCompilation: true) => 1,
  _ => 0,
};

int _isThrown(int handle) => _failureOf(handle) is _ThrownFailure ? 1 : 0;

/// Nothing here ends an isolate in this way.
int _isFatalError(int _) => 0;

int _getError(int handle) {
  final text = toCString(_failureOf(handle)?.text ?? '');
  final copy = allocateMemory(text.length);
  Bytes.at(copy, text.length).copy(0, text, 0, text.length);
  _mark(copy);
  return copy;
}

int _getException(int handle) => switch (_failureOf(handle)) {
  _ThrownFailure(:final error) => _newLocal(error),
  _ => _apiError('This handle is not that of an unhandled exception.'),
};

int _getTrace(int handle) => switch (_failureOf(handle)) {
  _ThrownFailure(:final trace) => _newLocal(trace ?? StackTrace.empty),
  _ => _apiError('This handle is not that of an unhandled exception.'),
};

int _newApiError(int text) => _apiError(textAt(text));

int _newCompilationError(int text) =>
    _newLocal(_ApiFailure(textAt(text), isCompilation: true));

int _newThrown(int handle) => switch (_read(handle)) {
  null => _apiError('Null cannot be thrown.'),
  _ApiFailure(:final text) => _newLocal(_ThrownFailure(text, null)),
  _ThrownFailure() => handle,
  final error => _newLocal(_ThrownFailure(error, null)),
};

/// Goes on where the program has called C.
int _propagate(int handle) {
  _propagated =
      _failureOf(handle) ??
      _ApiFailure('Dart_PropagateError: This handle is not that of an error.');
  returnFromC();
}

int _fromPersistent(int handle) => _newLocal(_read(handle));

int _newPersistent(int handle) =>
    _handle((_persistents ??= Table()).add(_read(handle)), _persistent);

int _setPersistent(int persistent, int handle) {
  _persistents?[_place(persistent)] = _read(handle);
  return 0;
}

/// Handles that a finalizer of C has deleted while the collector ran, each with
/// the address of the next.
var _deleted = 0;

int _deleteHandle(int handle) {
  if (isReleasing()) {
    final memory = allocateMemory(16);
    store64(memory, handle);
    store64(memory + 8, _deleted);
    _deleted = memory;
  } else {
    if (_deleted != 0) _removeDeleted();
    _removeHandle(handle);
  }
  return 0;
}

int _deleteFinalizable(int handle, int _) => _deleteHandle(handle);

void _removeDeleted() {
  while (_deleted != 0) {
    final memory = _deleted;
    _deleted = loadInt64(memory + 8);
    _removeHandle(loadInt64(memory));
    freeMemory(memory);
  }
}

void _removeHandle(int handle) {
  final place = _place(handle);
  if (handle & _tag == _persistent) {
    _persistents?.remove(place);
    return;
  }
  final release = _weaklyHeld[place]!._release;
  if (release.isDue) {
    freeMemory(release.token);
    release.cancel();
  }
  _weaklyHeld.remove(place);
}

int _newWeak(int handle, int peer, int size, int callback) =>
    _holdWeakly(handle, peer, size, callback, keepsHandle: true);

int _newFinalizable(int handle, int peer, int size, int callback) =>
    _holdWeakly(handle, peer, size, callback, keepsHandle: false);

int _holdWeakly(
  int handle,
  int peer,
  int size,
  int callback, {
  required bool keepsHandle,
}) {
  _removeDeleted();
  final object = _read(handle);
  // These have no identity.
  if (callback == 0 ||
      object == null ||
      object is num ||
      object is bool ||
      object is String ||
      object is Record ||
      object is _Failure) {
    return 0;
  }
  final record = allocateMemory(24);
  final release = Release(
    object,
    _codeAnywhere<_Take1>(_finalize),
    record,
    size,
  );
  final result = _handle(
    _weaklyHeld.add(_WeaklyHeld(WeakSlot(object), release)),
    _weak,
  );
  store64(record, callback);
  store64(record + 8, peer);
  store64(record + 16, keepsHandle ? 0 : result);
  return result;
}

/// Runs in the collector, so that it must not touch an object.
int _finalize(int record) {
  final handle = loadInt64(record + 16);
  callFunction(loadInt64(record), 0, loadInt64(record + 8));
  freeMemory(record);
  return handle == 0 ? 0 : _deleteHandle(handle);
}

int _fromWeak(int handle) => _newLocal(_weaklyHeld[_place(handle)]?.object);

int _currentIsolate() {
  final isolate = currentIsolate();
  return isolate == 0 ? 1 : isolate;
}

int _exitIsolate() {
  enterThread(0);
  return 0;
}

int _enterIsolate(int isolate) {
  enterThread(isolate);
  callFunction(_codeInIsolate<_Take1>(_claim), 0, 0);
  return 0;
}

int _claim(int _) {
  claimThread();
  return 0;
}

int _mainPort() => placeForC(mailbox, noSuchReceiver);

int _post(int port, int handle) {
  if (port == 0 || loadInt64(port + 8) == noReceiver) return 0;
  try {
    portOf(port).send(_read(handle));
    return 1;
  } on ArgumentError {
    return 0;
  }
}

int _newSendPort(int port) => port == 0
    ? _apiError('Dart_NewSendPort: The port is illegal.')
    : _newLocal(portOf(port));

/// A `Dart_PortEx` has two words, which Windows for x64 passes in memory.
int _newSendPortWithOrigin(int port, int _) =>
    _newSendPort(isWindows && !isArm64 ? loadInt64(port) : port);

int _portOf(int handle, int place) {
  if (_read(handle) case final SendPort port) {
    store64(place, port.nativePort);
    return _newLocal(null);
  }
  return _apiError('Dart_SendPortGetId: The object is no SendPort.');
}

int _portWithOriginOf(int handle, int place) {
  final result = _portOf(handle, place);
  if (_isError(result) == 0) store64(place + 8, loadInt64(place));
  return result;
}

int _ownsPort(int port) => port != 0 && loadInt64(port) == mailbox ? 1 : 0;

int _enterScope() {
  _mark(0);
  return 0;
}

int _exitScope() {
  _closeScope();
  return 0;
}

int _isNull(int handle) => _read(handle) == null ? 1 : 0;

int _null() => _newLocal(null);

typedef _Take0 = IntPtr Function();
typedef _Take1 = IntPtr Function(IntPtr);
typedef _Take2 = IntPtr Function(IntPtr, IntPtr);
typedef _Take3 = IntPtr Function(IntPtr, IntPtr, IntPtr);
typedef _Take4 = IntPtr Function(IntPtr, IntPtr, IntPtr, IntPtr);

Map<String, int> get _api => {
  'Dart_PostCObject': _codeAnywhere<_Take2>(internal.postCObject),
  'Dart_PostInteger': _codeAnywhere<_Take2>(internal.postInteger),
  'Dart_NewNativePort': _codeOfVisitor<_Take3>(openNativePort),
  'Dart_NewConcurrentNativePort': _codeOfVisitor<_Take3>(openNativePort),
  'Dart_CloseNativePort': _codeOfVisitor<_Take1>(internal.closeNativePort),
  'Dart_IsError': _codeInIsolate<_Take1>(_isError),
  'Dart_IsApiError': _codeInIsolate<_Take1>(_isApiError),
  'Dart_IsUnhandledExceptionError': _codeInIsolate<_Take1>(_isThrown),
  'Dart_IsCompilationError': _codeInIsolate<_Take1>(_isCompilationError),
  'Dart_IsFatalError': _codeInIsolate<_Take1>(_isFatalError),
  'Dart_GetError': _codeInIsolate<_Take1>(_getError),
  'Dart_ErrorHasException': _codeInIsolate<_Take1>(_isThrown),
  'Dart_ErrorGetException': _codeInIsolate<_Take1>(_getException),
  'Dart_ErrorGetStackTrace': _codeInIsolate<_Take1>(_getTrace),
  'Dart_NewApiError': _codeInIsolate<_Take1>(_newApiError),
  'Dart_NewCompilationError': _codeInIsolate<_Take1>(_newCompilationError),
  'Dart_NewUnhandledExceptionError': _codeInIsolate<_Take1>(_newThrown),
  'Dart_PropagateError': _codeInIsolate<_Take1>(_propagate),
  'Dart_HandleFromPersistent': _codeInIsolate<_Take1>(_fromPersistent),
  'Dart_HandleFromWeakPersistent': _codeInIsolate<_Take1>(_fromWeak),
  'Dart_NewPersistentHandle': _codeInIsolate<_Take1>(_newPersistent),
  'Dart_SetPersistentHandle': _codeInIsolate<_Take2>(_setPersistent),
  'Dart_DeletePersistentHandle': _codeInIsolate<_Take1>(_deleteHandle),
  'Dart_NewWeakPersistentHandle': _codeInIsolate<_Take4>(_newWeak),
  'Dart_DeleteWeakPersistentHandle': _codeInIsolate<_Take1>(_deleteHandle),
  'Dart_NewFinalizableHandle': _codeInIsolate<_Take4>(_newFinalizable),
  'Dart_DeleteFinalizableHandle': _codeInIsolate<_Take2>(_deleteFinalizable),
  'Dart_CurrentIsolate': _codeInIsolate<_Take0>(_currentIsolate),
  'Dart_ExitIsolate': _codeInIsolate<_Take0>(_exitIsolate),
  'Dart_EnterIsolate': _codeAnywhere<_Take1>(_enterIsolate),
  'Dart_GetMainPortId': _codeInIsolate<_Take0>(_mainPort),
  'Dart_Post': _codeInIsolate<_Take2>(_post),
  'Dart_NewSendPort': _codeInIsolate<_Take1>(_newSendPort),
  'Dart_NewSendPortEx': _codeInIsolate<_Take2>(_newSendPortWithOrigin),
  'Dart_SendPortGetId': _codeInIsolate<_Take2>(_portOf),
  'Dart_SendPortGetIdEx': _codeInIsolate<_Take2>(_portWithOriginOf),
  'Dart_GetCurrentThreadOwnsIsolate': _codeInIsolate<_Take1>(_ownsPort),
  'Dart_EnterScope': _codeInIsolate<_Take0>(_enterScope),
  'Dart_ExitScope': _codeInIsolate<_Take0>(_exitScope),
  'Dart_IsNull': _codeInIsolate<_Take1>(_isNull),
  'Dart_Null': _codeInIsolate<_Take0>(_null),
};

/// A `DartApi`: two versions of 32 bits and the address of pairs of a name and
/// a function, after which a pair without a name comes.
final Pointer<Void> _apiData = () {
  joinThread();
  final api = _api;
  final data = keepMemory(16 + 16 * (api.length + 1));
  store32(data, NativeApi.majorVersion);
  store32(data + 4, NativeApi.minorVersion);
  store64(data + 8, data + 16);
  var pair = data + 16;
  for (final MapEntry(key: name, value: code) in api.entries) {
    final text = toCString(name);
    final place = keepMemory((text.length + 7) & -8);
    Bytes.at(place, text.length).copy(0, text, 0, text.length);
    store64(pair, place);
    store64(pair + 8, code);
    pair += 16;
  }
  return Pointer<Void>._(data);
}();
