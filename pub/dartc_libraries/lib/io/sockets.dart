part of 'io.dart';

abstract interface class RawServerSocket() implements Stream<RawSocket> {
  external static Future<RawServerSocket> bind(
    address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  });
  int get port;
  InternetAddress get address;
  Future<RawServerSocket> close();
}

abstract interface class ServerSocket() implements _ServerSocketBase<Socket> {
  external static Future<ServerSocket> bind(
    address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  });
  int get port;
  InternetAddress get address;
  Future<ServerSocket> close();

  external static Future<ServerSocket> _bind(
    address,
    int port,
    int backlog,
    bool v6Only,
    bool shared,
  );
}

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

final class RawSocketOption {
  const new(this.level, this.option, this.value);
  external factory fromInt(int level, int option, int value);
  external factory fromBool(int level, int option, bool value);
  final int level;
  final int option;
  final Uint8List value;
  external static int get levelSocket;
  external static int get levelIPv4;
  external static int get IPv4MulticastInterface;
  external static int get levelIPv6;
  external static int get IPv6MulticastInterface;
  external static int get levelTcp;
  external static int get levelUdp;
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

abstract interface class RawSocket() implements Stream<RawSocketEvent> {
  abstract bool readEventsEnabled;
  abstract bool writeEventsEnabled;
  external static Future<RawSocket> connect(
    host,
    int port, {
    sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  });
  external static Future<ConnectionTask<RawSocket>> startConnect(
    host,
    int port, {
    sourceAddress,
    int sourcePort = 0,
  });
  int available();
  Uint8List? read([int? len]);
  SocketMessage? readMessage([int? count]);
  int write(List<int> buffer, [int offset = 0, int? count]);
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
  Future<RawSocket> close();
  void shutdown(SocketDirection direction);
  bool setOption(SocketOption option, bool enabled);
  Uint8List getRawOption(RawSocketOption option);
  void setRawOption(RawSocketOption option);
}

abstract interface class Socket() implements Stream<Uint8List>, IOSink {
  external static Future<Socket> connect(
    host,
    int port, {
    sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  });
  external static Future<ConnectionTask<Socket>> startConnect(
    host,
    int port, {
    sourceAddress,
    int sourcePort = 0,
  });
  external static Future<Socket> _connect(
    host,
    int port,
    sourceAddress,
    int sourcePort,
    Duration? timeout,
  );
  external static Future<ConnectionTask<Socket>> _startConnect(
    host,
    int port,
    sourceAddress,
    int sourcePort,
  );

  void destroy();
  bool setOption(SocketOption option, bool enabled);
  Uint8List getRawOption(RawSocketOption option);
  void setRawOption(RawSocketOption option);
  void addError(Object error, [StackTrace? stackTrace]);
  int get port;
  int get remotePort;
  InternetAddress get address;
  InternetAddress get remoteAddress;
  Future close();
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

abstract interface class _ServerSocketBase<T extends Socket>()
    implements Stream<T> {
  int get port;
  InternetAddress get address;
  Future<_ServerSocketBase<T>> close();
}
