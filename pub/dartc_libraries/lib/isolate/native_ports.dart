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
  final mailbox = makeMailbox(_refuse);
  final port = placeForC(mailbox, firstReceiverOf(mailbox));
  return _startWith(mailbox, name, () => _NativePort(port, handler)) ? port : 0;
}

/// `Dart_NewConcurrentNativePort`. Up to [size] isolates call [handler] at once.
int openConcurrentNativePort(int name, int handler, int size) {
  if (size < 1) return 0;
  if (size == 1) return openNativePort(name, handler, 0);
  final mailbox = makeMailbox(_refuse);
  final port = placeForC(mailbox, firstReceiverOf(mailbox));
  return _startWith(mailbox, name, () => _SharedPort(port, handler, size))
      ? port
      : 0;
}

/// Starts an isolate that has [mailbox] and runs [body] first. False if there is
/// no thread.
bool _startWith(int mailbox, int name, void Function() body) {
  final start = _Start(
    body,
    isPaused: false,
    errorsAreFatal: true,
    onExit: null,
    onError: null,
    name: name == 0 ? null : textAt(name),
  );
  _Parcel(start).send(mailbox, controlNumberOf(mailbox));
  return startIsolate(mailbox);
}

/// `Dart_CloseNativePort`. Gives 1 if [port] was open.
int closeNativePort(int port) {
  if (port == 0) return 0;
  final mailbox = loadInt64(port), number = firstReceiverOf(mailbox);
  if (!forgetPlace(mailbox, number)) return 0;
  endReceiver(mailbox, number);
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

/// Leaves its messages to [_Worker]s, of which it starts one if all others are
/// busy and there are fewer than [_most].
final class _SharedPort(super._port, super._handler, var int _most)
    extends _NativePort {
  this {
    onControl = (message) => _idle.add(_open(message) as int);
  }

  /// The mailboxes of the workers that wait, and how many workers there are.
  final _idle = <int>[];
  var _count = 0;

  @override
  void receive(int message) {
    if (_idle.isEmpty && _count < _most) {
      // The system may give no more threads.
      _startWorker() ? _count++ : _most = _count;
    }
    // Without any other thread this one does the work.
    if (_count == 0) return super.receive(message);
    awaitControls(() => _idle.isNotEmpty);
    final worker = _idle.removeLast();
    _forward(message, worker, firstReceiverOf(worker));
  }

  bool _startWorker() {
    final own = mailbox, worker = makeMailbox(_refuse);
    final port = _port, handler = _handler;
    return _startWith(worker, 0, () => _Worker(port, handler, own));
  }

  /// Every worker tells of its last message before this ends.
  @override
  void onClosed() {
    awaitControls(() => _idle.length == _count);
    for (final worker in _idle) {
      endReceiver(worker, firstReceiverOf(worker));
    }
  }
}

/// Tells the port at [_shared] whenever it waits for a message.
final class _Worker(super._port, super._handler, final int _shared)
    extends _NativePort {
  this {
    _wait();
  }

  void _wait() => _Parcel(mailbox).send(_shared, controlNumberOf(_shared));

  @override
  void receive(int message) {
    super.receive(message);
    _wait();
  }
}
