// Handles of the Dart API, which C has for objects while calls of it run, and
// the functions of that API that the runtime does.
import 'dart:_heap/machine.dart'
    show callNative, frameAddress, load8, load64, nativeFrame, store8, store64;
import 'dart:_heap/objects.dart' as heap show apiNames, exit;
import 'dart:_internal' show FinalizerEntry;
import 'dart:ffi' show Pointer, Struct, Union;
import 'dart:_heap/finalizers.dart' show isFinalizerCall;
import 'dart:_heap/unwind.dart' show raiseFrom;
import 'dart:typed_data' show Int64List;

// What handles are for, in their lowest 3 bits. The others are the number of
// the handle among those of its kind.
const _localKind = 1, _persistentKind = 2, _weakKind = 3, _finalizableKind = 4;

/// What local handles are for, the first one first, and texts for C that are
/// there as long.
final List<Object?> _locals = [];

/// How many local handles there were before each scope that runs.
final List<int> _scopes = [];

/// Of each call of C with handles that runs: how many local handles and
/// scopes there were before it, its frame, and the innermost call of C that
/// ran before it, which tells it apart.
Int64List _calls = Int64List(4 * _callWords);
int _callCount = 0;
const _callWords = 4;

/// What persistent, weak and finalizable handles are for, and the numbers of
/// those that are no longer used.
final List<Object?> _lasting = [];
final List<int> _freeLasting = [];

/// A text for C, which is freed with the handles of its scope.
final class _Text {
  final int address;

  _Text(this.address);
}

/// What a weak or finalizable handle has: the entry whose value is what it
/// refers to, which the collector clears, and whose function of C it calls
/// then with what has the finalizer and the peer of the handle.
final class _Weak {
  final FinalizerEntry entry;
  final int token;

  _Weak(this.entry, this.token);
}

/// The function of C that the collector calls for objects that C gave with a
/// finalizer, given what has the finalizer and its peer, which it frees.
int get _handleFinalizer => load64(nativePorts() + _handleFinalizerPlace);
const _handleFinalizerPlace = 80;

/// Has the finalizer [callback] of C called with [peer] once [object] is
/// collected, or at the end, as for handles of the official runtime, and
/// counts [size] bytes for it outside the collector.
FinalizerEntry _finalizeWith(Object? object, int callback, int peer, int size) {
  final token = _allocate(16);
  if (token == 0) throw OutOfMemoryError();
  store64(token, callback);
  store64(token + 8, peer);
  // Null is never collected, as the official runtime has it.
  final value = object ?? _nullValue;
  final FinalizerEntry entry;
  try {
    entry = FinalizerEntry.native(value, null, _handleFinalizer, token);
  } catch (_) {
    _free(token);
    rethrow;
  }
  if (size > 0) entry.setExternalSize(size);
  return entry;
}

/// What entries have in place of null, which the collector would take for an
/// object that is gone.
final Object _nullValue = Object();

/// Errors that C has handles for.
sealed class _Error {}

final class _ApiError extends _Error {
  final String message;

  _ApiError(this.message);
}

final class _CompilationError extends _Error {
  final String message;

  _CompilationError(this.message);
}

final class _UnhandledError extends _Error {
  final Object exception;
  final StackTrace? trace;

  _UnhandledError(this.exception, this.trace);
}

/// How many local handles there are, before those for a call are made.
int _handleCount() => _locals.length;

/// Starts a call of C with handles, before which there were [count] local
/// handles. Gives how many such calls ran before.
int _enterHandles(int count) {
  final at = _callCount * _callWords;
  if (at == _calls.length) {
    _calls = Int64List(at * 2)..setAll(0, _calls);
  }
  _calls[at] = count;
  _calls[at + 1] = _scopes.length;
  return _callCount++;
}

/// Ends the call of C with handles that started when [depth] such calls ran,
/// unless it ended already.
void _leaveHandlesTo(int depth) {
  if (_callCount > depth) _leaveHandles();
}

/// Calls C as [block] tells, which may throw where this is called. Nothing is
/// created before, which could change the block.
void _callWithHandles(int block) {
  final at = (_callCount - 1) * _callWords;
  _calls[at + 2] = frameAddress();
  _calls[at + 3] = load64(nativeFrame());
  callNative(block);
}

/// Ends the call of C with handles that runs.
void _leaveHandles() {
  final at = --_callCount * _callWords;
  _scopes.length = _calls[at + 1];
  _truncate(_calls[at]);
}

/// Lets there be [count] local handles.
void _truncate(int count) {
  while (_locals.length > count) {
    if (_locals.removeLast() case _Text(:final address)) _free(address);
  }
}

int _newHandle(Object? object) {
  _locals.add(object);
  return (_locals.length - 1) << 3 | _localKind;
}

/// What the local or persistent [handle] is for.
Object? _objectOfHandle(int handle) => switch (handle & 7) {
  _localKind => _locals[handle >> 3],
  _persistentKind => _lasting[handle >> 3],
  _ => null,
};

/// [object], which C gave, or what it is the error of thrown.
Object? _checkHandle(Object? object) => switch (object) {
  _UnhandledError(:final exception, trace: null) => throw exception,
  _UnhandledError(:final exception, :final trace?) => Error.throwWithStackTrace(
    exception,
    trace,
  ),
  _ApiError(:final message) => _fail(message, 255),
  _CompilationError(:final message) => _fail(message, 254),
  _ => object,
};

/// The error of what a function of C that the program made threw.
Object _unhandledError(Object exception, Object trace) =>
    _UnhandledError(exception, trace is StackTrace ? trace : null);

/// Ends the program with [code] after writing [message], as the official
/// runtime does where errors cannot be caught.
Never _fail(String message, int code) {
  final bytes = _utf8Of('$message\n');
  _writePipe(2, bytes, _lengthOf(bytes));
  heap.exit(code);
}

/// Throws [exception] where the innermost call of C was made, with handles or
/// not, as the official runtime does. The handles of that call go.
Never _throwToCall(Object exception, StackTrace trace) {
  // The frame of what makes the call, which keeps the one made before.
  final frame = load64(nativeFrame());
  if (frame == 0) _fail('$exception', 255);
  final outer = load64(frame - 8);
  // A function of C that finalizes has no Dart that called it.
  if (isFinalizerCall(outer)) _fail('$exception', 255);
  if (_callCount > 0 && _calls[(_callCount - 1) * _callWords + 3] == outer) {
    _leaveHandles();
  }
  store64(nativeFrame(), outer);
  raiseFrom(frame, exception, trace);
}

/// Does what `Dart_PropagateError` does with [error].
Never _propagate(Object? error) => switch (error) {
  _UnhandledError(:final exception, :final trace) => _throwToCall(
    exception,
    trace ?? StackTrace.empty,
  ),
  _ApiError(:final message) => _fail(message, 255),
  _CompilationError(:final message) => _fail(message, 254),
  _ => _fail(
    "Dart_PropagateError expects argument 'handle' to be an error handle.",
    255,
  ),
};

/// Keeps [value] for a handle of [kind].
int _keep(Object? value, int kind) {
  if (_freeLasting.isEmpty && _lasting.length >= _sweepAt) _sweep();
  final int number;
  if (_freeLasting.isNotEmpty) {
    number = _freeLasting.removeLast();
    _lasting[number] = value;
  } else {
    number = _lasting.length;
    _lasting.add(value);
  }
  return number << 3 | kind;
}

/// How many lasting handles there are when those of finalizable handles whose
/// objects were collected are found next, as the official runtime deletes
/// them.
int _sweepAt = 64;

void _sweep() {
  for (final (number, value) in _lasting.indexed) {
    if (value is _Weak && value.entry.function == 0 && value.token < 0) {
      _lasting[number] = null;
      _freeLasting.add(number);
    }
  }
  _sweepAt = 2 * (_lasting.length - _freeLasting.length) + 64;
}

void _forget(int handle) {
  final number = handle >> 3;
  if (_lasting[number] case final _Weak weak) {
    final entry = weak.entry;
    // Once its function was called, the collector freed what it was given.
    if (entry.function != 0) {
      entry
        ..function = 0
        ..setExternalSize(0);
      _free(weak.token.abs());
    }
  }
  _lasting[number] = null;
  _freeLasting.add(number);
}

/// The most bytes that can be told to be held outside the collector.
const _mostOutside = 1 << 60;

/// A weak handle for [object], whose finalizer calls [callback] with [peer],
/// or 0 where the official runtime gives none: for small integers, pointers,
/// structs and unions, without a callback and for a wrong size.
int _weakHandle(Object? object, int kind, int peer, int size, int callback) {
  final isSmall = object is int && object >= -_smallest && object < _smallest;
  if (callback == 0 || isSmall || object is Pointer) return 0;
  if (object is Struct || object is Union) return 0;
  if (size < 0 || size > _mostOutside) return 0;
  final entry = _finalizeWith(object, callback, peer, size);
  final token = entry.argument;
  // Finalizable handles are deleted once their objects are collected.
  final mark = kind == _finalizableKind ? -token : token;
  return _keep(_Weak(entry, mark), kind);
}

/// The least integer that the official runtime keeps in a word, negated.
const _smallest = 1 << 62;

/// The text of [error] that `Dart_GetError` gives.
String _messageOf(Object? error) => switch (error) {
  _ApiError(:final message) || _CompilationError(:final message) => message,
  _UnhandledError(:final exception, :final trace) =>
    'Unhandled exception:\n$exception\n$trace',
  _ => '',
};

/// The error that the official runtime gives for [value], an argument [name]
/// of [function] that is not of [type]: an error is given as it is.
Object _typeError(String function, String name, String type, Object? value) =>
    switch (value) {
      _Error() => value,
      null => _argumentError(
        "$function expects argument '$name' to be non-null.",
      ),
      _ => _argumentError(
        "$function expects argument '$name' to be of type $type.",
      ),
    };

Object _argumentError(String message) =>
    _UnhandledError(ArgumentError(message), null);

/// The text of [error] that the official runtime gives C, without a line
/// break at the end.
String _errorString(Object? error) {
  final text = _messageOf(error);
  return text.endsWith('\n') ? text.substring(0, text.length - 1) : text;
}

/// The text of an error for C, without a line break at the end.
int _errorText(Object? error) {
  final address = _utf8Of(_errorString(error));
  _locals.add(_Text(address));
  return address;
}

/// The id and the origin of [value] stored at [address], as
/// `Dart_SendPortGetId` and `Dart_SendPortGetIdEx` do.
Object? _idOf(String function, Object? value, int address, {bool ex = false}) {
  if (value is! _SendPortImpl)
    return _typeError(function, 'port', 'SendPort', value);
  if (address == 0) {
    return _ApiError("$function expects argument 'port_id' to be non-null.");
  }
  store64(address, value.nativePort);
  if (ex) store64(address + 8, value._origin);
  return null;
}

/// A send port for [number], as `Dart_NewSendPort` and `Dart_NewSendPortEx`
/// make it.
Object _newSendPort(String function, int number, int? origin) {
  if (number == 0) return _ApiError('$function: illegal port_id 0.');
  return _portOf(number, origin);
}

/// The functions of the API that the runtime does, by their names, given the
/// block of the call. Each gives its result.
final _byName = <String, int Function(int block)>{
  'Dart_IsError': (block) => _flag(_argument(block, 0) is _Error),
  'Dart_IsApiError': (block) => _flag(_argument(block, 0) is _ApiError),
  'Dart_IsUnhandledExceptionError': (block) =>
      _flag(_argument(block, 0) is _UnhandledError),
  'Dart_IsCompilationError': (block) =>
      _flag(_argument(block, 0) is _CompilationError),
  'Dart_IsFatalError': (block) => 0,
  'Dart_GetError': (block) => _errorText(_argument(block, 0)),
  'Dart_ErrorHasException': (block) =>
      _flag(_argument(block, 0) is _UnhandledError),
  'Dart_ErrorGetException': (block) => _newHandle(switch (_argument(block, 0)) {
    _UnhandledError(:final exception) => exception,
    _Error() => _ApiError('This error is not an unhandled exception error.'),
    _ => _ApiError('Can only get exceptions from error handles.'),
  }),
  'Dart_ErrorGetStackTrace': (block) => _newHandle(switch (_argument(
    block,
    0,
  )) {
    _UnhandledError(:final trace) => trace,
    _Error() => _ApiError('This error is not an unhandled exception error.'),
    _ => _ApiError('Can only get stacktraces from error handles.'),
  }),
  'Dart_NewApiError': (block) =>
      _newHandle(_ApiError(_textFromC(_word(block, 0)))),
  'Dart_NewCompilationError': (block) =>
      _newHandle(_CompilationError(_textFromC(_word(block, 0)))),
  'Dart_NewUnhandledExceptionError': (block) =>
      _newHandle(switch (_argument(block, 0)) {
        // Errors without exceptions become their texts.
        _ApiError() || _CompilationError() => _UnhandledError(
          _errorString(_argument(block, 0)),
          null,
        ),
        final _Error error => error,
        null => _typeError(
          'Dart_NewUnhandledExceptionError',
          'exception',
          'Instance',
          null,
        ),
        final exception => _UnhandledError(exception, null),
      }),
  'Dart_PropagateError': (block) => _propagate(_argument(block, 0)),
  'Dart_HandleFromPersistent': (block) =>
      _newHandle(_lasting[_word(block, 0) >> 3]),
  'Dart_HandleFromWeakPersistent': (block) => _newHandle(
    switch ((_lasting[_word(block, 0) >> 3] as _Weak).entry.value) {
      final value when identical(value, _nullValue) => null,
      final value => value,
    },
  ),
  'Dart_NewPersistentHandle': (block) =>
      _keep(_argument(block, 0), _persistentKind),
  'Dart_SetPersistentHandle': (block) {
    _lasting[_word(block, 0) >> 3] = _argument(block, 1);
    return 0;
  },
  'Dart_DeletePersistentHandle': (block) => _forgetting(_word(block, 0)),
  'Dart_NewWeakPersistentHandle': (block) => _weakHandle(
    _argument(block, 0),
    _weakKind,
    _word(block, 1),
    _word(block, 2),
    _word(block, 3),
  ),
  'Dart_DeleteWeakPersistentHandle': (block) => _forgetting(_word(block, 0)),
  'Dart_NewFinalizableHandle': (block) => _weakHandle(
    _argument(block, 0),
    _finalizableKind,
    _word(block, 1),
    _word(block, 2),
    _word(block, 3),
  ),
  'Dart_DeleteFinalizableHandle': (block) => _forgetting(_word(block, 0)),
  'Dart_GetMainPortId': (block) =>
      (Isolate.current.controlPort as _SendPortImpl).nativePort,
  'Dart_Post': (block) =>
      _flag(_postObject(_word(block, 0), _argument(block, 1))),
  'Dart_NewSendPort': (block) =>
      _newHandle(_newSendPort('Dart_NewSendPort', _word(block, 0), null)),
  'Dart_NewSendPortEx': (block) => _newHandle(
    _newSendPort('Dart_NewSendPortEx', _word(block, 0), _word(block, 1)),
  ),
  'Dart_SendPortGetId': (block) => _newHandle(
    _idOf('Dart_SendPortGetId', _argument(block, 0), _word(block, 1)),
  ),
  'Dart_SendPortGetIdEx': (block) => _newHandle(
    _idOf(
      'Dart_SendPortGetIdEx',
      _argument(block, 0),
      _word(block, 1),
      ex: true,
    ),
  ),
  'Dart_EnterScope': (block) {
    _scopes.add(_locals.length);
    return 0;
  },
  'Dart_ExitScope': (block) {
    _truncate(_scopes.removeLast());
    return 0;
  },
  'Dart_IsNull': (block) => _flag(_argument(block, 0) == null),
  'Dart_Null': (block) => _newHandle(null),
};

/// Those functions, by their numbers, as the names that the program has tell.
final List<int Function(int block)?> _byNumber = _numbered();

List<int Function(int block)?> _numbered() {
  final found = <int Function(int block)?>[];
  for (var at = heap.apiNames(); load8(at) != 0;) {
    final name = _textFromC(at);
    found.add(_byName[name]);
    at += name.length + 1;
  }
  return found;
}

int _word(int block, int index) => load64(block + index * 8);
Object? _argument(int block, int index) => _objectOfHandle(_word(block, index));
int _flag(bool value) => value ? 1 : 0;

/// A persistent handle for what [handle] is for, which a call that is done
/// later takes in its place.
int _keepHandle(int handle) => _keep(_objectOfHandle(handle), _persistentKind);

/// Gives up the persistent [handle] that [_keepHandle] gave.
void _forgetHandle(int handle) => _forget(handle);

int _forgetting(int handle) {
  _forget(handle);
  return 0;
}

/// Posts [object] to [port], as `Dart_Post` does. Gives whether it was given
/// to the inbox of the port.
bool _postObject(int port, Object? object) {
  if (port == 0) return false;
  // The official runtime refuses what C could not be given either, also for
  // ports that are not there.
  _checkForC(object, Set.identity());
  final send = _portOf(port);
  if (send._origin == 0 && !send._native) return false;
  return send._prepare(object)();
}

/// Does the function of the API with [number] for C, given the block of the
/// call. What it throws is thrown where C was called.
void _runApi(int number, int block) {
  try {
    final result = _byNumber[number]!(block);
    store64(block + _resultWords, result);
  } catch (exception, trace) {
    _throwToCall(exception, trace);
  }
}

/// Where results that are words go in the block of a call.
const _resultWords = 160;

/// The UTF-8 of [text], with a 0 after it, in memory that `malloc` gave.
int _utf8Of(String text) {
  final bytes = _utf8(text);
  final address = _allocate(bytes.length + 1);
  if (address == 0) throw OutOfMemoryError();
  for (var i = 0; i < bytes.length; i++) {
    store8(address + i, bytes[i]);
  }
  store8(address + bytes.length, 0);
  return address;
}

int _lengthOf(int address) {
  var end = address;
  while (load8(end) != 0) {
    end++;
  }
  return end - address;
}
