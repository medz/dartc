part of 'io.dart';

/// Connects to the first address of a host that answers.
final class _Connecting(
  final Object? _host,
  final int _port,
  Object? source,
  int sourcePort,
  Duration? timeout,
) {
  this {
    if (timeout != null) {
      _limit = Timer(timeout, () => _giveUp('Connection timed out'));
    }
    _start(source, sourcePort).onError(_fail);
  }

  final _connected = Completer<_RawSocket>();
  Timer? _limit;

  /// The addresses that were not tried yet.
  List<InternetAddress> _addresses = const [];

  /// Where the connection comes from, as far as the program says. Without an
  /// address it is any of the kind that the other side has.
  _Address? _source;
  var _sourcePort = 0;
  final _attempts = <_Attempt>{};

  /// Starts the next attempt when the last one takes long.
  Timer? _next;
  static const _patience = Duration(milliseconds: 250);

  /// The error of the first attempt that failed.
  SocketException? _failure;

  Future<_RawSocket> get result => _connected.future;

  Future<void> _start(Object? source, int sourcePort) async {
    _checkPort(_port);
    _source = switch (source) {
      null => null,
      final InternetAddress address => address,
      final String text => InternetAddress(text),
      _ => throw ArgumentError.value(source, 'sourceAddress'),
    } as _Address?;
    _sourcePort = _checkPort(sourcePort);
    final addresses = await _addressesOf(_host);
    _addresses = [
      ...addresses.where((address) => address.type != .IPv6),
      ...addresses.where((address) => address.type == .IPv6),
    ];
    _tryNext();
  }

  void _tryNext() {
    _next?.cancel();
    while (!_connected.isCompleted && _addresses.isNotEmpty) {
      final address = _addresses.first;
      _addresses = _addresses.sublist(1);
      if (_try(address as _Address)) {
        _next = Timer(_patience, _tryNext);
        return;
      }
    }
    if (_attempts.isEmpty) _finish()?.completeError(_failure!);
  }

  /// Begins to connect. False if it is over at once.
  bool _try(_Address address) {
    final target = address._at(_port);
    final file = openSocket(target.family, .stream);
    if (file < 0) return _failed(address, -file);
    final source =
        _source ??
        (_sourcePort == 0
            ? null
            : target.family == .ipv4
            ? InternetAddress.anyIPv4
            : InternetAddress.anyIPv6);
    var result = source == null
        ? 0
        : bindSocket(file, (source as _Address)._at(_sourcePort));
    if (result >= 0) result = connectSocket(file, target);
    if (result >= 0) {
      _succeed(file, address);
      return true;
    }
    if (result != -ErrorCode.inProgress) {
      closeFile(file);
      return _failed(address, -result);
    }
    _attempts.add(
      _Attempt(file, address, this)..watch(forReading: false, forWriting: true),
    );
    return true;
  }

  bool _failed(InternetAddress address, int code) {
    _failure ??= SocketException(
      'Cannot connect',
      osError: _osError(code),
      address: address,
      port: _port,
    );
    return false;
  }

  void _end(_Attempt attempt) {
    _attempts.remove(attempt);
    final error = takeSocketError(attempt.file);
    if (error == 0) {
      attempt.unwatch();
      return _succeed(attempt.file, attempt._address);
    }
    attempt.close();
    _failed(attempt._address, error);
    _tryNext();
  }

  void _succeed(int file, InternetAddress address) =>
      _finish()!.complete(_RawSocket(file, address));

  void _fail(Object error, StackTrace trace) =>
      _finish()?.completeError(error, trace);

  void cancel() => _giveUp('Connection attempt cancelled');

  void _giveUp(String message) => _finish()?.completeError(
    SocketException(
      message,
      address: _host is InternetAddress ? _host : null,
      port: _port,
    ),
  );

  /// Ends all that is under way. Gives what is still to be completed.
  Completer<_RawSocket>? _finish() {
    if (_connected.isCompleted) return null;
    _limit?.cancel();
    _next?.cancel();
    _addresses = const [];
    for (final attempt in _attempts) {
      attempt.close();
    }
    _attempts.clear();
    return _connected;
  }
}

final class _Attempt(
  super.file,
  final InternetAddress _address,
  final _Connecting _connecting,
) extends Watcher {
  /// A connection within the machine is often there at once.
  @override
  bool look() {
    if (!isConnectOver(file)) return false;
    _connecting._end(this);
    return true;
  }

  @override
  void onReadable() {}

  @override
  void onWritable() => _connecting._end(this);
}
