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

/// An object for C, which can be null.
final class _Held(var Object? object);

/// An object that C does not keep alive.
final class _WeaklyHeld(final WeakSlot<Object> _slot, final Release _release) {
  Object? get object => _slot.target;
}

// A handle is a place in one of these tables. Its last bits tell which.
const _local = 4, _persistent = 2, _weak = 6;
const _tag = 7;
int _handle(int place, int table) => place << 3 | table;
int _place(int handle) => handle >> 3;

final _locals = <Object?>[];
final _persistents = Table<_Held>();
final _weaklyHeld = Table<_WeaklyHeld>();

/// Where the locals and the texts of each scope start.
final _scopes = <(int, int)>[];

/// Memory with texts for C.
final _texts = <int>[];

/// What ends the last call of C.
_Failure? _propagated;

int _newLocal(Object? object) {
  _locals.add(object);
  return _handle(_locals.length - 1, _local);
}

Object? _read(int handle) => switch (handle & _tag) {
  _local => _locals[_place(handle)],
  _persistent => _persistents[_place(handle)]!.object,
  _ => null,
};

/// The object that C passes to a function of the program.
Object? _objectOf(int handle) => switch (_read(handle)) {
  final _Failure failure => failure.raise(),
  final object => object,
};

void _openScope() => _scopes.add((_locals.length, _texts.length));

void _closeScope() {
  if (_scopes.isEmpty) return;
  final (locals, texts) = _scopes.removeLast();
  _locals.length = locals;
  while (_texts.length > texts) {
    freeMemory(_texts.removeLast());
  }
}

/// Opens the scope of a call of C. Gives how many there were.
int _enterC() {
  final count = _scopes.length;
  _openScope();
  return count;
}

/// Closes the scopes of a call of C and throws what C has propagated.
void _leaveC(int count) {
  while (_scopes.length > count) {
    _closeScope();
  }
  if (_propagated case final failure?) {
    _propagated = null;
    failure.raise();
  }
}

/// As [_leaveC], for a call that gave [handle].
Object? _leaveWith(int handle, int count) {
  final object = _read(handle);
  _leaveC(count);
  return object is _Failure ? object.raise() : object;
}

/// What C gets if a function that gives a handle throws.
int _thrownHandle(Object error, StackTrace trace) =>
    _newLocal(_ThrownFailure(error, trace));
