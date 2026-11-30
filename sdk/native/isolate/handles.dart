// Handles of the Dart API, which C has for objects while calls of it run, and
// the functions of that API that the runtime does.
import 'dart:_heap/machine.dart'
    show callNative, frameAddress, load8, load64, nativeFrame, store8, store64;
import 'dart:_heap/objects.dart' as heap show apiNames, exit;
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
/// ran before it.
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

/// What a weak or finalizable handle has: what it refers to, if anything, and
/// what tells its finalizer apart.
final class _Weak {
  final WeakReference<Object>? reference;

  _Weak(this.reference);
}

/// What the function [callback] of C is called with once an object is
/// collected, and the handle for it.
final class _Finalization {
  final int handle, callback, peer;

  _Finalization(this.handle, this.callback, this.peer);
}

final _finalizer = Finalizer<_Finalization>((finalization) {
  // The official runtime deletes finalizable handles as well. Weak ones are
  // there until C deletes them, and then refer to null.
  final handle = finalization.handle;
  if (handle & 7 == _finalizableKind) _forget(handle);
  _finalize(finalization.callback, finalization.peer);
});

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

/// Starts a call of C with handles.
void _enterHandles() {
  final at = _callCount * _callWords;
  if (at == _calls.length) {
    _calls = Int64List(at * 2)..setAll(0, _calls);
  }
  _calls[at] = _locals.length;
  _calls[at + 1] = _scopes.length;
  _callCount++;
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

/// Throws [exception] where the innermost call of C with handles was made.
Never _throwToCall(Object exception, StackTrace trace) {
  if (_callCount == 0) _fail('$exception', 255);
  final at = (_callCount - 1) * _callWords;
  _leaveHandles();
  store64(nativeFrame(), _calls[at + 3]);
  raiseFrom(_calls[at + 2], exception, trace);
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

void _forget(int handle) {
  final number = handle >> 3;
  if (_lasting[number] case final _Weak weak) _finalizer.detach(weak);
  _lasting[number] = null;
  _freeLasting.add(number);
}

/// A weak handle for [object], whose finalizer calls [callback] with [peer],
/// or 0 if objects like it are never collected.
int _weakHandle(Object? object, int kind, int peer, int callback) {
  if (object == null || object is num || object is bool || object is String) {
    return 0;
  }
  final weak = _Weak(kind == _weakKind ? WeakReference(object) : null);
  final handle = _keep(weak, kind);
  if (callback != 0) {
    _finalizer.attach(
      object,
      _Finalization(handle, callback, peer),
      detach: weak,
    );
  }
  return handle;
}

/// The text of [error] that `Dart_GetError` gives.
String _messageOf(Object? error) => switch (error) {
  _ApiError(:final message) || _CompilationError(:final message) => message,
  _UnhandledError(:final exception, :final trace) =>
    'Unhandled exception:\n$exception\n$trace',
  _ => '',
};

/// The error that the official runtime gives for what is not a send port.
Object _notSendPort(String function) => _UnhandledError(
  ArgumentError("$function expects argument 'port' to be of type SendPort."),
  null,
);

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
  'Dart_GetError': (block) {
    final text = _utf8Of(_messageOf(_argument(block, 0)));
    _locals.add(_Text(text));
    return text;
  },
  'Dart_ErrorHasException': (block) =>
      _flag(_argument(block, 0) is _UnhandledError),
  'Dart_ErrorGetException': (block) => _newHandle(switch (_argument(block, 0)) {
    _UnhandledError(:final exception) => exception,
    _ => _ApiError('This error handle has no exception.'),
  }),
  'Dart_ErrorGetStackTrace': (block) =>
      _newHandle(switch (_argument(block, 0)) {
        _UnhandledError(:final trace) => trace,
        _ => _ApiError('This error handle has no stack trace.'),
      }),
  'Dart_NewApiError': (block) =>
      _newHandle(_ApiError(_textFromC(_word(block, 0)))),
  'Dart_NewCompilationError': (block) =>
      _newHandle(_CompilationError(_textFromC(_word(block, 0)))),
  'Dart_NewUnhandledExceptionError': (block) => _newHandle(
    _UnhandledError(switch (_argument(block, 0)) {
      // Errors without exceptions become their messages.
      _ApiError(:final message) || _CompilationError(:final message) => message,
      final exception => exception as Object,
    }, null),
  ),
  'Dart_PropagateError': (block) => _propagate(_argument(block, 0)),
  'Dart_HandleFromPersistent': (block) =>
      _newHandle(_lasting[_word(block, 0) >> 3]),
  'Dart_HandleFromWeakPersistent': (block) =>
      _newHandle((_lasting[_word(block, 0) >> 3] as _Weak).reference?.target),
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
    _word(block, 3),
  ),
  'Dart_DeleteWeakPersistentHandle': (block) => _forgetting(_word(block, 0)),
  'Dart_NewFinalizableHandle': (block) => _weakHandle(
    _argument(block, 0),
    _finalizableKind,
    _word(block, 1),
    _word(block, 3),
  ),
  'Dart_DeleteFinalizableHandle': (block) => _forgetting(_word(block, 0)),
  'Dart_GetMainPortId': (block) =>
      (Isolate.current.controlPort as _SendPortImpl).nativePort,
  'Dart_Post': (block) =>
      _flag(_postObject(_word(block, 0), _argument(block, 1))),
  'Dart_NewSendPort': (block) => _newHandle(_portOf(_word(block, 0))),
  'Dart_NewSendPortEx': (block) => _newHandle(_portOf(_word(block, 0))),
  'Dart_SendPortGetId': (block) => _newHandle(switch (_argument(block, 0)) {
    final _SendPortImpl port => _storing(_word(block, 1), port.nativePort),
    _ => _notSendPort('Dart_SendPortGetId'),
  }),
  'Dart_SendPortGetIdEx': (block) => _newHandle(switch (_argument(block, 0)) {
    final _SendPortImpl port => _storing(
      _word(block, 1),
      port.nativePort,
      origin: 0,
    ),
    _ => _notSendPort('Dart_SendPortGetIdEx'),
  }),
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

int _forgetting(int handle) {
  _forget(handle);
  return 0;
}

/// Stores [number] at [address], and [origin] after it if given, giving no
/// error.
Object? _storing(int address, int number, {int? origin}) {
  store64(address, number);
  if (origin != null) store64(address + 8, origin);
  return null;
}

/// Posts [object] to [port], as `Dart_Post` does, if there is that port.
bool _postObject(int port, Object? object) {
  // The official runtime refuses what C could not be given either, also for
  // ports that are not there.
  _checkForC(object, Set.identity());
  final send = _portOf(port) as _SendPortImpl;
  if (send._inbox == 0) return false;
  send.send(object);
  return true;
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
