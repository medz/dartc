// Ports, which take messages for the isolate that has them.
import 'dart:_internal' show NativePortHolder;

@patch
class ReceivePort {
  @patch
  factory ReceivePort([String debugName = '']) => _ReceivePortImpl(debugName);

  @patch
  factory ReceivePort.fromRawReceivePort(RawReceivePort rawPort) =>
      _ReceivePortImpl.fromRawReceivePort(rawPort);
}

@patch
class Capability {
  @patch
  factory Capability() => _CapabilityImpl(_newCapability());
}

final class _CapabilityImpl implements Capability {
  final int _number;

  _CapabilityImpl(this._number);

  bool operator ==(Object other) =>
      other is _CapabilityImpl && other._number == _number;

  String toString() => 'Capability';

  int get hashCode => _number.hashCode;
}

@patch
class RawReceivePort {
  @patch
  factory RawReceivePort([Function? handler, String debugName = '']) =>
      _RawReceivePortImpl()..handler = handler;
}

/// Like the official one, a stream of what a raw port takes.
final class _ReceivePortImpl extends Stream implements ReceivePort {
  _ReceivePortImpl([String debugName = ''])
    : this.fromRawReceivePort(RawReceivePort(null, debugName));

  _ReceivePortImpl.fromRawReceivePort(this._rawPort)
    : _controller = StreamController(sync: true) {
    _controller.onCancel = close;
    _rawPort.handler = _controller.add;
  }

  final RawReceivePort _rawPort;
  final StreamController _controller;

  SendPort get sendPort => _rawPort.sendPort;

  StreamSubscription listen(
    void onData(message)?, {
    Function? onError,
    void onDone()?,
    bool? cancelOnError,
  }) => _controller.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  void close() {
    _rawPort.close();
    _controller.close();
  }
}

final class _RawReceivePortImpl implements RawReceivePort {
  final int _number;
  Function? _handler;
  bool _isOpen = true, _keepsAlive = true;

  /// Whether other isolates may know it, by its send port.
  bool _isShared = false;

  _RawReceivePortImpl() : _number = _Inbox.current.newPort() {
    final inbox = _Inbox.current;
    inbox.ports[_number] = this;
    inbox.keepers++;
  }

  void set handler(Function? value) {
    _handler = value;
  }

  SendPort get sendPort {
    final inbox = _Inbox.current.address;
    if (_isOpen && !_isShared) {
      _share(inbox, _number);
      _isShared = true;
    }
    return _SendPortImpl(_number, inbox);
  }

  void close() {
    if (!_isOpen) return;
    _isOpen = false;
    final inbox = _Inbox.current;
    inbox.ports.remove(_number);
    if (_isShared) _unshare(inbox.address, _number);
    _removeNativePorts(inbox.address, number: _number);
    if (_keepsAlive) inbox.keepers--;
  }

  bool get keepIsolateAlive => _keepsAlive;

  void set keepIsolateAlive(bool value) {
    if (_isOpen && value != _keepsAlive) {
      _Inbox.current.keepers += value ? 1 : -1;
    }
    _keepsAlive = value;
  }

  bool operator ==(Object other) =>
      other is _RawReceivePortImpl && other._number == _number;

  // That of its send port, without making one, which would share the port.
  int get hashCode => _SendPortImpl._hashOf(_number);
}

final class _SendPortImpl implements SendPort, NativePortHolder {
  final int _number;

  /// The inbox of the isolate that has the port.
  final int _inbox;

  /// What the official runtime calls the origin of the port: the group of
  /// isolates that has it, or 0 for native ports and those that are not
  /// there. Messages to ports of other origins are limited to what C can be
  /// given.
  final int _origin;

  _SendPortImpl(this._number, this._inbox, [int? origin])
    : _origin =
          origin ??
          (_inbox == 0 || _inbox & _nativeInbox != 0 ? 0 : _groupOrigin);

  void send(Object? message) => _prepare(message)();

  /// What sends [message], once it has been checked and copied.
  bool Function() _prepare(Object? message) {
    if (_origin != _groupOrigin && _inbox & _nativeInbox == 0) {
      _checkForC(message, Set.identity());
    }
    return _sending(_inbox, _number, message);
  }

  int get nativePort => _nativePortOf(_number, _inbox);

  String toString() => 'SendPort';

  bool operator ==(Object other) =>
      other is _SendPortImpl && other._number == _number;

  // As the official runtime has it.
  int get hashCode => _hashOf(_number);

  static int _hashOf(int number) =>
      ((number >> 32).toSigned(32) ^ number.toSigned(32)) & (1 << 62) - 1;
}

/// The origin of the ports of isolates: what tells the group of isolates of
/// the program apart, which all isolates have.
final int _groupOrigin = nativePorts();
