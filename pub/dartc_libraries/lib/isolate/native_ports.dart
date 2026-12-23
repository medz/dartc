part of 'internal.dart';

/// The number that C has for [port].
int nativePortOf(SendPort port) {
  final _SendPort(:_mailbox, :_id) = port as _SendPort;
  return placeForC(_mailbox, _id);
}

/// The port that C knows as [place].
SendPort portOf(int place) => _SendPort(loadInt64(place), loadInt64(place + 8));

/// `Dart_NewNativePort`. The port gets an isolate of its own, which calls
/// [handler] for one message after the other.
int openNativePort(int name, int handler, int _) {
  final mailbox = makeMailbox();
  final port = placeForC(mailbox, _nativeReceiver);
  final start = _Start(
    () => _NativePort(port, handler),
    isPaused: false,
    errorsAreFatal: true,
    onExit: null,
    onError: null,
    name: name == 0 ? null : textAt(name),
  );
  _Parcel(start).send(mailbox, _controlId);
  return startIsolate(mailbox) ? port : 0;
}

/// The number of the first receiver in an isolate, to which C can send before
/// it is there.
const _nativeReceiver = 0;

/// `Dart_CloseNativePort`. Gives 1 if [port] was open.
int closeNativePort(int port) {
  if (port == 0) return 0;
  final mailbox = loadInt64(port);
  if (!forgetPlace(mailbox, _nativeReceiver)) return 0;
  endReceiver(mailbox, _nativeReceiver);
  return 1;
}

final class _NativePort(final int _port, final int _handler) extends Receiver {
  this {
    addReceiver(this);
    holdProgram();
  }

  @override
  void receive(int message) {
    final memory = _CWriter();
    final object = memory.write(_open(message));
    callFunction(_handler, _port, object);
    memory.free();
  }

  @override
  void drop(int message) => _refuse(message);
}
