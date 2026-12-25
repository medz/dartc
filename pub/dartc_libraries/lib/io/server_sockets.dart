part of 'io.dart';

/// A socket that takes connections.
abstract interface class RawServerSocket() implements Stream<RawSocket> {
  /// Listens at [address], a name or an [InternetAddress]. With [port] 0 the
  /// system chooses one.
  static Future<RawServerSocket> bind(
    dynamic address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  }) async => _RawServerSocket(
    await _listenAt(address, port, backlog, v6Only, shared),
    shared,
  );

  int get port;
  InternetAddress get address;
  Future<RawServerSocket> close();
}

/// A socket that takes connections, each of which is a [Socket].
abstract interface class ServerSocket() implements _ServerSocketBase<Socket> {
  /// Listens at [address], a name or an [InternetAddress]. With [port] 0 the
  /// system chooses one.
  static Future<ServerSocket> bind(
    dynamic address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  }) => switch (IOOverrides.current) {
    null => _bind(address, port, backlog, v6Only, shared),
    final overrides => overrides.serverSocketBind(
      address,
      port,
      backlog: backlog,
      v6Only: v6Only,
      shared: shared,
    ),
  };

  @override
  int get port;
  @override
  InternetAddress get address;
  @override
  Future<ServerSocket> close();

  static Future<ServerSocket> _bind(
    dynamic address,
    int port,
    int backlog,
    bool v6Only,
    bool shared,
  ) async => _ServerSocket(
    await _listenAt(address, port, backlog, v6Only, shared),
    shared,
  );
}

abstract interface class _ServerSocketBase<T extends Socket>()
    implements Stream<T> {
  int get port;
  InternetAddress get address;
  Future<_ServerSocketBase<T>> close();
}

Future<int> _listenAt(
  Object? host,
  int port,
  int backlog,
  bool v6Only,
  bool isShared,
) async {
  _checkPort(port);
  RangeError.checkNotNegative(backlog, 'backlog');
  final address = (await _addressesOf(host)).first;
  final target = (address as _Address)._at(port);
  if (isShared) {
    for (final other in _Acceptor._shared) {
      if (other._isAt(target, v6Only)) return duplicateSocket(other.file);
    }
  }
  int checked(int result) => result >= 0
      ? result
      : throw SocketException(
          'Cannot listen',
          osError: _osError(-result),
          address: address,
          port: port,
        );
  final file = checked(openSocket(target.family, .stream));
  try {
    if (target.family != .unix) {
      final level = SocketLevel.socket;
      final option = system.isWindows && !isShared
          ? SocketOptionCode.exclusiveAddress
          : SocketOptionCode.reuseAddress;
      setSocketNumber(file, level, option, 1);
      if (isShared && !system.isWindows) {
        setSocketNumber(file, level, SocketOptionCode.reusePort, 1);
      }
    }
    if (target.family == .ipv6) {
      setSocketNumber(
        file,
        SocketLevel.ipv6,
        SocketOptionCode.onlyIpv6,
        v6Only ? 1 : 0,
      );
    }
    checked(bindSocket(file, target));
    const usual = 1024;
    checked(listenSocket(file, backlog == 0 ? usual : backlog));
  } on SocketException {
    closeFile(file);
    rethrow;
  }
  return file;
}

/// Takes connections while somebody listens to the stream.
final class _Acceptor<T>(
  super.file,

  /// Whether others take connections of the same port too.
  final bool _isShared,
  final T Function(int file) _open,
) extends Watcher {
  this {
    if (_isShared) _shared.add(this);
  }

  static final _shared = <_Acceptor<Object?>>[];

  late final SocketAddress _address = localAddress(file)!;

  /// An address of IPv6 that is not for all hosts takes no IPv4 whatever
  /// `v6Only` was, and Linux then changes the option.
  bool _isAt(SocketAddress address, bool v6Only) =>
      address.port == _address.port &&
      _Address(address) == _Address(_address) &&
      (address.family != .ipv6 ||
          _Address(address)._groups != '::' ||
          getSocketNumber(file, SocketLevel.ipv6, SocketOptionCode.onlyIpv6) ==
              (v6Only ? 1 : 0));

  late final _controller = StreamController<T>(
    onListen: _update,
    onPause: _update,
    onResume: _update,
    onCancel: close,
    sync: true,
  );

  var _isClosed = false;

  void _update() => watch(
    forReading: !_isClosed && _controller.hasListener && !_controller.isPaused,
    forWriting: false,
  );

  @override
  void onReadable() => look();

  @override
  bool look() {
    var isHandled = false;
    // The others get their turn between the connections.
    for (var left = _isShared ? 1 : 16; left > 0; left--) {
      if (_isClosed || _controller.isPaused) break;
      final accepted = acceptSocket(file);
      if (accepted == -ErrorCode.again) break;
      isHandled = true;
      if (accepted >= 0) {
        _controller.add(_open(accepted));
        continue;
      }
      // Whoever wanted to connect gave up.
      if (accepted == -ErrorCode.aborted) continue;
      _controller.addError(
        SocketException(
          'Cannot accept a connection',
          osError: _osError(-accepted),
          address: _Address(_address),
          port: _address.port,
        ),
      );
      // Most likely no more files can be open, so it takes others to go on.
      watch(forReading: false, forWriting: false);
      Timer(const Duration(milliseconds: 100), _update);
      break;
    }
    return isHandled;
  }

  @override
  void onWritable() {}

  @override
  void close() {
    if (_isClosed) return;
    _isClosed = true;
    _shared.remove(this);
    super.close();
    _controller.close();
  }
}

base class _Listening<T>(final _Acceptor<T> _acceptor) extends Stream<T> {
  InternetAddress get address => _Address(_acceptor._address);
  int get port => _acceptor._address.port;

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _acceptor._controller.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
}

final class _RawServerSocket(int file, bool isShared)
    extends _Listening<RawSocket>
    implements RawServerSocket {
  this : super(_Acceptor(file, isShared, _RawSocket.new));

  @override
  Future<RawServerSocket> close() async {
    _acceptor.close();
    return this;
  }
}

final class _ServerSocket(int file, bool isShared)
    extends _Listening<Socket>
    implements ServerSocket {
  this : super(_Acceptor(file, isShared, (file) => _Socket(_RawSocket(file))));

  @override
  Future<ServerSocket> close() async {
    _acceptor.close();
    return this;
  }
}
