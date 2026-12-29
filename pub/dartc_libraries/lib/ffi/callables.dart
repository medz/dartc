part of 'ffi.dart';

// The compiler calls the functions that nothing here does, for the external
// members, and reads what C needs.
// ignore_for_file: unused_element, unused_field_from_primary_constructor

/// A function of C that calls one of the program.
@pragma('vm:isolate-unsendable')
abstract final class NativeCallable<T extends Function>._(
  final Pointer<NativeFunction<T>> nativeFunction,
) {
  external factory isolateLocal(Function callback, {Object? exceptionalReturn});

  external factory isolateGroupBound(
    Function callback, {
    Object? exceptionalReturn,
  });

  external factory listener(Function callback);

  this {
    holdProgram();
  }

  var _isOpen = true;
  var _holds = true;

  bool get keepIsolateAlive => _holds;

  set keepIsolateAlive(bool value) {
    if (!_isOpen || value == _holds) return;
    _holds = value;
    value ? holdProgram() : letProgramEnd();
  }

  void close() {
    if (!_isOpen) return;
    keepIsolateAlive = false;
    _isOpen = false;
    _release();
  }

  void _release();
}

/// Its function of C calls the one function that it is made for.
final class _DirectCallable<T extends Function>(int code)
    extends NativeCallable<T> {
  this : super._(Pointer._(code));

  @override
  void _release() {}
}

/// Its function of C finds what to call in [_callbacks].
final class _LocalCallable<T extends Function>(
  final int _index,
  final Trampoline _trampoline,
) extends NativeCallable<T> {
  this : super._(Pointer._(_trampoline.code));

  @override
  void _release() {
    _callbacks.remove(_index);
    _trampoline.close();
  }
}

/// Its function of C sends a message to the thread that made it.
final class _ListenerCallable<T extends Function>(
  final Trampoline _trampoline,
  final int _index,
) extends NativeCallable<T> {
  this : super._(Pointer._(_trampoline.code));

  @override
  void _release() => closeReceiver(_index);
}

/// What the function of C for a [_LocalCallable] calls, and the word it gives
/// if that throws.
final class _Callback(final Function _function, final int _failure);

final _callbacks = Table<_Callback>();

_Callback _callbackAt(int index) => _callbacks[index]!;

final class _Listener(
  /// Calls the function with the arguments in a message.
  final void Function(int message) _onMessage,
) extends Receiver {
  Trampoline? _trampoline;

  @override
  void receive(int message) => _onMessage(message);

  @override
  void onClosed() => _trampoline!.close();
}

/// Calls [function] with the arguments in [message] by the code at [reader].
external void _deliver(int reader, Function function, int message);

Pointer<NativeFunction<T>> _functionAt<T extends Function>(int code) =>
    Pointer._(code);

/// A function of C for a static one, which has the same as long as the isolate
/// lives.
Pointer<NativeFunction<T>> _functionFor<T extends Function>(
  Function function,
  int failure,
  int code,
) => Pointer._(
  (_functions[(function, failure, code)] ??= Trampoline.open(
    code,
    _callbacks.add(_Callback(function, failure)),
    0,
  )).code,
);

final _functions = <(Function, int, int), Trampoline>{};

NativeCallable<T> _openDirect<T extends Function>(int code) =>
    _DirectCallable(code);

NativeCallable<T> _openLocal<T extends Function>(
  Function function,
  int failure,
  int code,
) {
  final index = _callbacks.add(_Callback(function, failure));
  return _LocalCallable(index, Trampoline.open(code, index, 0));
}

NativeCallable<T> _openListener<T extends Function>(
  Function function,
  int reader,
  int code,
) {
  // A message comes to the event loop, but the function belongs to this zone.
  final listener = _Listener(
    Zone.current.bindUnaryCallbackGuarded(
      (message) => _deliver(reader, function, message),
    ),
  );
  final index = addReceiver(listener);
  final trampoline = Trampoline.open(code, index, mailboxForC());
  listener._trampoline = trampoline;
  return _ListenerCallable(trampoline, index);
}
