part of 'internal.dart';

/// Sends messages to one receive port.
abstract interface class SendPort() implements Capability {
  void send(Object? message);

  @override
  bool operator ==(Object other);

  @override
  int get hashCode;
}

/// Leads to the receiver [_id] of [_mailbox].
final class const _SendPort(final int _mailbox, final int _id)
    implements SendPort {
  @override
  void send(Object? message) => _Parcel(message).send(_mailbox, _id);

  @override
  bool operator ==(Object other) =>
      other is _SendPort && other._mailbox == _mailbox && other._id == _id;

  @override
  int get hashCode => Object.hash(_mailbox, _id);
}

/// Receives messages in the root zone.
abstract interface class RawReceivePort {
  factory([Function? handler, String debugName = '']) =>
      _RawReceivePort(_handlerOf(handler));

  set handler(Function? newHandler);

  void close();

  SendPort get sendPort;

  /// Whether the isolate goes on as long as this is open.
  abstract bool keepIsolateAlive;
}

/// Any function can be [handler], so only a program that uses this has a call
/// that can lead to each of them.
void Function(Object?)? _handlerOf(Function? handler) => switch (handler) {
  null => null,
  void Function(Object?) any => any,
  void Function(Never) one => (message) => (one as Function)(message),
  _ => throw ArgumentError.value(
    handler,
    'handler',
    'Cannot be called with one argument',
  ),
};

@pragma('vm:isolate-unsendable')
final class _RawReceivePort([var void Function(Object?)? _handler])
    extends Receiver
    implements RawReceivePort {
  var _isOpen = true;
  var _holds = true;

  @override
  late final SendPort sendPort;

  this {
    onUndelivered = _refuse;
    sendPort = _SendPort(mailbox, addReceiver(this));
    holdProgram();
  }

  @override
  set handler(Function? newHandler) => _handler = _handlerOf(newHandler);

  @override
  void receive(int message) {
    final handler = _handler;
    if (handler == null) return _refuse(message);
    final value = _open(message);
    Zone.root.runGuarded(() => handler(value));
  }

  @override
  void drop(int message) => _refuse(message);

  @override
  void close() {
    if (!_isOpen) return;
    keepIsolateAlive = false;
    _isOpen = false;
    removeReceiver(this);
  }

  @override
  bool get keepIsolateAlive => _holds;

  @override
  set keepIsolateAlive(bool value) {
    if (!_isOpen || value == _holds) return;
    _holds = value;
    value ? holdProgram() : letProgramEnd();
  }
}

/// A stream of the messages of one port, which ends with [close].
abstract interface class ReceivePort implements Stream<dynamic> {
  factory([String debugName = '']) {
    final raw = _RawReceivePort(), port = _ReceivePort(raw);
    raw._handler = port._messages.add;
    return port;
  }

  factory fromRawReceivePort(RawReceivePort rawPort) {
    final port = _ReceivePort(rawPort);
    rawPort.handler = port._messages.add;
    return port;
  }

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic message)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  });

  void close();

  SendPort get sendPort;
}

@pragma('vm:isolate-unsendable')
final class _ReceivePort(final RawReceivePort _port)
    extends Stream<dynamic>
    implements ReceivePort {
  late final _messages = StreamController<dynamic>(onCancel: close, sync: true);

  @override
  SendPort get sendPort => _port.sendPort;

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic message)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _messages.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  void close() {
    _port.close();
    _messages.close();
  }
}
