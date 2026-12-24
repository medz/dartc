part of 'ffi.dart';

// The compiler calls these around calls of C.
// ignore_for_file: unused_element

/// What a handle of C stands for that is no object of the program.
sealed class _Failure() {
  String get text;

  /// Throws in place of the call of C that the failure ends.
  Never raise();
}

final class _ThrownFailure(final Object error, final StackTrace? trace)
    extends _Failure {
  @override
  String get text => '$error';

  @override
  Never raise() => switch (trace) {
    null => throw error,
    final trace => Error.throwWithStackTrace(error, trace),
  };
}

/// No code of the program may see this one, so the program ends.
final class _ApiFailure(
  @override final String text, {
  final bool isCompilation = false,
}) extends _Failure {
  @override
  Never raise() {
    writeErrorText('$text\n');
    exitProgram(255);
  }
}

/// An object that C does not keep alive.
final class _WeaklyHeld(final WeakSlot<Object> _slot, final Release _release) {
  Object? get object => _slot.target;
}

// A handle is a place in one of these tables. Its last bits tell which.
const _local = 4, _persistent = 2, _weak = 6;
const _tag = 7;
int _handle(int place, int table) => place << 3 | table;
int _place(int handle) => handle >> 3;

/// The locals of all open scopes, of which the last start at the place where
/// their scope was opened.
Storage<Object?> _locals = Storage<Object?>.empty();
var _localCount = 0;

/// There from the first persistent handle on.
Table<Object?>? _persistents;
final _weaklyHeld = Table<_WeaklyHeld>();

/// What ends with the local at [_place], which is its own: the memory of a text
/// for C, or a scope that C has opened if [_text] is zero.
final class _Mark(final int _place, final int _text, final _Mark? _before);

_Mark? _lastMark;

/// What ends the last call of C.
_Failure? _propagated;

int _newLocal(Object? object) {
  final place = _localCount;
  if (place == _locals.length) {
    rare();
    _locals = _locals.grow(2 * place + 16, place, true);
  }
  _locals[place] = object;
  _localCount = place + 1;
  return _handle(place, _local);
}

void _mark(int text) {
  _lastMark = _Mark(_localCount, text, _lastMark);
  _newLocal(null);
}

Object? _read(int handle) => switch (handle & _tag) {
  _local => _locals[_place(handle)],
  _persistent => _persistents?[_place(handle)],
  _ => null,
};

/// The object that C passes to a function of the program.
Object? _objectOf(int handle) => switch (_read(handle)) {
  final _Failure failure => failure.raise(),
  final object => object,
};

/// Ends the scope that C has opened last.
void _closeScope() {
  var mark = _lastMark;
  while (mark != null && mark._text != 0) {
    mark = mark._before;
  }
  if (mark != null) _leaveC(mark._place);
}

/// Opens the scope of a call of C. Gives where its locals start.
int _enterC() => _localCount;

/// Ends the locals from [start] on, and with them their marks. Then throws what
/// C has propagated.
void _leaveC(int start) {
  final locals = _locals, count = _localCount;
  if (count > start) {
    for (var place = start; place < count; place++) {
      locals[place] = null;
    }
    _localCount = start;
  }
  if (_lastMark != null) _endMarks(start);
  if (_propagated case final failure?) {
    _propagated = null;
    failure.raise();
  }
}

void _endMarks(int start) {
  rare();
  var mark = _lastMark;
  while (mark != null && mark._place >= start) {
    if (mark._text != 0) freeMemory(mark._text);
    mark = mark._before;
  }
  _lastMark = mark;
}

/// As [_leaveC], for a call that gave [handle].
Object? _leaveWith(int handle, int start) {
  final object = _read(handle);
  _leaveC(start);
  return object is _Failure ? object.raise() : object;
}

/// What C gets if a function that gives a handle throws.
int _thrownHandle(Object error, StackTrace trace) =>
    _newLocal(_ThrownFailure(error, trace));
