part of 'io.dart';

/// The directions in which a socket works.
final class const SocketDirection._(final String _name) {
  static const receive = SocketDirection._('receive');
  static const send = SocketDirection._('send');
  static const both = SocketDirection._('both');

  @override
  String toString() => 'SocketDirection.$_name';
}

/// Something that a socket does or not.
final class const SocketOption._(final String _name) {
  /// Whether small parts go out at once instead of waiting for others.
  static const tcpNoDelay = SocketOption._('tcpNoDelay');

  @override
  String toString() => 'SocketOption.$_name';
}

/// An option as `setsockopt` and `getsockopt` take it.
final class const RawSocketOption(
  final int level,
  final int option,

  /// The value to set, or room for the one to get.
  final Uint8List value,
) {
  /// An option that is an `int` of C.
  factory fromInt(int level, int option, int value) =>
      ._(level, option, Bytes(4)..set32(0, value));

  factory fromBool(int level, int option, bool value) =>
      .fromInt(level, option, value ? 1 : 0);

  new _(int level, int option, Bytes value)
    : this(level, option, listOf(value, value.length) as Uint8List);

  static int get levelSocket => SocketLevel.socket;
  static int get levelIPv4 => SocketLevel.ipv4;
  static int get IPv4MulticastInterface => SocketOptionCode.multicastInterface;
  static int get levelIPv6 => SocketLevel.ipv6;
  static int get IPv6MulticastInterface =>
      SocketOptionCode.ipv6MulticastInterface;
  static int get levelTcp => SocketLevel.tcp;
  static int get levelUdp => SocketLevel.udp;
}

/// What happened to a socket.
class const RawSocketEvent._(final String _name) {
  static const read = RawSocketEvent._('read');
  static const write = RawSocketEvent._('write');
  static const readClosed = RawSocketEvent._('readClosed');
  static const closed = RawSocketEvent._('closed');

  @override
  String toString() => 'RawSocketEvent.$_name';
}

/// A connection that is under way.
final class ConnectionTask<S>._(
  final Future<S> socket,
  final void Function() _onCancel,
) {
  static ConnectionTask<T> fromSocket<T extends Socket>(
    Future<T> socket,
    void Function() onCancel,
  ) => ._(socket, onCancel);

  /// Gives up. The future of [socket] then completes with an error.
  void cancel() => _onCancel();
}

/// A connection that tells when there is something to do, and does nothing by
/// itself.
abstract interface class RawSocket() implements Stream<RawSocketEvent> {
  /// Whether the stream tells about something to read, and about its end.
  abstract bool readEventsEnabled;

  /// Whether the stream tells once when the socket takes bytes.
  abstract bool writeEventsEnabled;

  /// Connects to [host], a name or an [InternetAddress].
  static Future<RawSocket> connect(
    dynamic host,
    int port, {
    dynamic sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) => _Connecting(host, port, sourceAddress, sourcePort, timeout).result;

  /// Like [connect], for those who may give up.
  static Future<ConnectionTask<RawSocket>> startConnect(
    dynamic host,
    int port, {
    dynamic sourceAddress,
    int sourcePort = 0,
  }) async {
    final attempt = _Connecting(host, port, sourceAddress, sourcePort, null);
    return ConnectionTask._(attempt.result, attempt.cancel);
  }

  /// How many bytes can be read.
  int available();

  /// Up to [len] bytes, or null if there are none.
  Uint8List? read([int? len]);

  /// Like [read], with what else came with the bytes.
  SocketMessage? readMessage([int? count]);

  /// Writes [count] bytes from [offset], and gives how many the system took.
  int write(List<int> buffer, [int offset = 0, int? count]);

  /// Like [write], with [controlMessages].
  int sendMessage(
    List<SocketControlMessage> controlMessages,
    List<int> data, [
    int offset = 0,
    int? count,
  ]);
  int get port;
  int get remotePort;
  InternetAddress get address;
  InternetAddress get remoteAddress;

  /// Ends the connection. What was received and not read is lost.
  Future<RawSocket> close();

  /// Ends the connection in one direction.
  void shutdown(SocketDirection direction);

  /// Whether the system took the [option].
  bool setOption(SocketOption option, bool enabled);
  Uint8List getRawOption(RawSocketOption option);
  void setRawOption(RawSocketOption option);
}

/// A connection: a stream of what the other side sends, and a sink for it.
abstract interface class Socket() implements Stream<Uint8List>, IOSink {
  /// Connects to [host], a name or an [InternetAddress].
  static Future<Socket> connect(
    dynamic host,
    int port, {
    dynamic sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) => switch (IOOverrides.current) {
    null => _connect(host, port, sourceAddress, sourcePort, timeout),
    final overrides => overrides.socketConnect(
      host,
      port,
      sourceAddress: sourceAddress,
      sourcePort: sourcePort,
      timeout: timeout,
    ),
  };

  /// Like [connect], for those who may give up.
  static Future<ConnectionTask<Socket>> startConnect(
    dynamic host,
    int port, {
    dynamic sourceAddress,
    int sourcePort = 0,
  }) => switch (IOOverrides.current) {
    null => _startConnect(host, port, sourceAddress, sourcePort),
    final overrides => overrides.socketStartConnect(
      host,
      port,
      sourceAddress: sourceAddress,
      sourcePort: sourcePort,
    ),
  };

  static Future<Socket> _connect(
    dynamic host,
    int port,
    dynamic sourceAddress,
    int sourcePort,
    Duration? timeout,
  ) => RawSocket.connect(
    host,
    port,
    sourceAddress: sourceAddress,
    sourcePort: sourcePort,
    timeout: timeout,
  ).then(_Socket.new);

  static Future<ConnectionTask<Socket>> _startConnect(
    dynamic host,
    int port,
    dynamic sourceAddress,
    int sourcePort,
  ) async {
    final task = await RawSocket.startConnect(
      host,
      port,
      sourceAddress: sourceAddress,
      sourcePort: sourcePort,
    );
    return ConnectionTask._(task.socket.then(_Socket.new), task.cancel);
  }

  /// Ends the connection in both directions. What was not written is lost.
  void destroy();

  /// Whether the system took the [option].
  bool setOption(SocketOption option, bool enabled);
  Uint8List getRawOption(RawSocketOption option);
  void setRawOption(RawSocketOption option);

  /// Not supported, since the other side cannot be told an error.
  @override
  void addError(Object error, [StackTrace? stackTrace]);
  int get port;
  int get remotePort;
  InternetAddress get address;
  InternetAddress get remoteAddress;

  /// Ends the direction to the other side, once it has all.
  @override
  Future close();
  @override
  Future get done;
}

/// An operation on a socket or address failed.
class SocketException implements IOException {
  const new(this.message, {this.osError, this.address, this.port});

  /// The socket is closed.
  const new closed()
    : message = 'Socket has been closed',
      osError = null,
      address = null,
      port = null;

  final String message;
  final OSError? osError;
  final InternetAddress? address;
  final int? port;

  @override
  String toString() => [
    'SocketException: $message',
    if (osError != null) ' ($osError)',
    if (address != null) ', address = ${address!.host}',
    if (port != null) ', port = $port',
  ].join();
}
