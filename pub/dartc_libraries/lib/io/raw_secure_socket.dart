part of 'io.dart';

/// Moves the bytes between a raw socket and the library for TLS.
final class _RawSecureSocket(
  final RawSocket _raw,
  SecurityContext? context,
  final TlsRequest _request, [

  /// The name that the other side was asked for by.
  final String? _host,
  StreamSubscription<RawSocketEvent>? subscription,
  List<int>? early,
]) extends _SocketEvents implements RawSecureSocket {
  this {
    if (subscription != null && subscription.isPaused) {
      throw ArgumentError.value(subscription, 'subscription', 'Is paused');
    }
    try {
      final used = _SecurityContext._of(context);
      final library = used._libraryFor(_request);
      _session = library.open(used._identity, _request)..onProgress = _progress;
    } on TlsFailure catch (failure) {
      _raw.close();
      throw TlsException._of(failure);
    } on TlsException {
      _raw.close();
      rethrow;
    }
    if (early != null) _session.receive(Uint8List.fromList(early));
    final events = subscription ?? _raw.listen(null);
    events
      ..onData(_handle)
      ..onError((Object error) => _fail(error))
      ..onDone(() {
        // After the end of both sides the library may still read the last.
        if (!_isInputOver) _fail(const SocketException.closed());
      });
    _raw
      ..readEventsEnabled = true
      ..writeEventsEnabled = false;
    // Whoever asked still has to get the future.
    scheduleMicrotask(_advance);
  }

  late final TlsSession _session;

  /// Completes with this once both sides agree.
  final _handshake = Completer<RawSecureSocket>();

  bool get _isConnected => _handshake.isCompleted;

  /// What was encrypted, of which the raw socket took the first [_sent] bytes.
  Uint8List _output = Uint8List(0);
  var _sent = 0;

  /// What was decrypted and not read yet.
  Uint8List _input = Uint8List(0);

  /// Whether the raw socket gives nothing more.
  var _isInputOver = false;

  void _handle(RawSocketEvent event) {
    if (_isClosed) return;
    switch (event) {
      case .read:
        if (_raw.read() case final bytes?) _session.receive(bytes);
        _advance();
      case .readClosed:
        _isInputOver = true;
        _session.receiveEnd();
        _advance();
      case .write:
        _flush();
        _tell();
      case .closed:
        break;
    }
  }

  void _fail(Object error, [StackTrace? trace]) {
    if (_isClosed) return;
    // A side that ended needs no notice that this one does.
    if (_isConnected) return _end(_hasSentAll && _isAtEnd ? null : error);
    _isClosed = true;
    _release();
    _handshake.completeError(error, trace);
  }

  void _giveUp() =>
      _fail(const SocketException('Connection attempt cancelled'));

  void _progress() {
    if (_isClosed) {
      _send();
      return _closeRaw();
    }
    _flush();
    _advance();
  }

  /// Goes on with what came.
  void _advance() {
    if (_isClosed) return;
    try {
      if (!_isConnected) {
        final isDone = _session.shakeHands();
        _flush();
        if (!isDone) return;
        selectedProtocol = _session.protocol;
        _handshake.complete(this);
      }
      _decrypt();
    } on TlsFailure catch (failure) {
      // The other side is told why.
      _flush();
      if (_request.thrown case (final error, final trace)? when !_isConnected) {
        return _fail(error, trace);
      }
      return _fail(
        _isConnected
            ? TlsException._of(failure)
            : TlsException._handshake(failure),
      );
    }
    _tell();
  }

  /// Gets the next part unless one is waiting.
  void _decrypt() {
    if (_input.isNotEmpty || _isAtEnd || _isClosed) return;
    // Most records have no more.
    const most = 16384;
    final bytes = _session.read(most);
    // An answer that the protocol itself asks for.
    _flush();
    if (bytes == null) {
      _isAtEnd = true;
    } else {
      _input = bytes;
    }
  }

  /// Whether the other side said that it sends no more.
  var _isAtEnd = false;

  /// Whether the raw socket took all that was written.
  bool get _takesMore => _sent == _output.length && !_session.isBusy;

  /// Tells the listener what it waits for.
  void _tell() {
    if (_awaitsRead) {
      if (_input.isNotEmpty) {
        _onReadable();
      } else if (_isAtEnd) {
        _endReads();
      }
    }
    if (_awaitsWrite && _takesMore) _onWritable();
  }

  @override
  void _update() {
    if (!_isConnected || _isClosed) return;
    _raw.readEventsEnabled = _wantsReads && _input.isEmpty && !_isAtEnd;
    if (_awaitsRead && (_input.isNotEmpty || _isAtEnd) ||
        _awaitsWrite && _takesMore) {
      _tellLater();
    }
  }

  var _isTelling = false;

  /// Not from within a call of the listener.
  void _tellLater() {
    if (_isTelling) return;
    _isTelling = true;
    scheduleMicrotask(() {
      _isTelling = false;
      if (!_isClosed) _tell();
    });
  }

  /// Sends what the library wrote. Gives whether the raw socket took all.
  bool _send() {
    while (true) {
      if (_sent == _output.length) {
        final next = _session.takeOutput();
        if (next == null) break;
        _output = next;
        _sent = 0;
      }
      _sent += _raw.write(_output, _sent);
      if (_sent < _output.length) {
        _raw.writeEventsEnabled = true;
        return false;
      }
    }
    return true;
  }

  void _flush() {
    if (!_send() || !_isEnding || _isWriteOver || _session.isBusy) return;
    _isWriteOver = true;
    _raw.shutdown(.send);
    if (_isReadOver) _end();
  }

  /// Whether nothing can be written any more, though the raw socket may not have
  /// taken all yet.
  var _isEnding = false;

  /// Whether the raw socket took all but the notice of the end.
  var _hasSentAll = false;

  @override
  int available() => _input.length;

  @override
  Uint8List? read([int? len]) {
    if (len != null && len < 0) throw ArgumentError.value(len, 'len');
    if (_isClosed || _isReadOver || _input.isEmpty || len == 0) return null;
    final input = _input;
    final end = min(len ?? input.length, input.length);
    _input = Uint8List.sublistView(input, end);
    try {
      _decrypt();
    } on TlsFailure catch (failure) {
      _fail(TlsException._of(failure));
    }
    _wasRead();
    return Uint8List.sublistView(input, 0, end);
  }

  @override
  int write(List<int> buffer, [int offset = 0, int? count]) {
    final end = _checkPart(buffer, offset, count);
    if (_isClosed || _isEnding || end == offset) return 0;
    // Nothing more until the raw socket took what is encrypted.
    if (!_takesMore) return 0;
    const most = 65536;
    final stop = min(end, offset + most);
    try {
      _session.write(_bytesFrom(buffer, offset, stop));
    } on TlsFailure catch (failure) {
      _fail(TlsException._of(failure));
      return 0;
    }
    _flush();
    return stop - offset;
  }

  @override
  void shutdown(SocketDirection direction) {
    if (_isClosed) return;
    if (direction != .receive && !_isEnding) {
      _hasSentAll = _takesMore;
      _lookForEnd();
      if (_isClosed) return;
      _isEnding = true;
      _session.end();
      _flush();
    }
    if (direction == .both) return _end();
    if (direction == .receive) _isAtEnd = true;
    _update();
  }

  /// Takes what came already, which can be the end of the other side.
  void _lookForEnd() {
    if (!_isConnected || _isInputOver || _raw.available() == 0) return;
    if (_raw.read() case final bytes?) _session.receive(bytes);
    try {
      _decrypt();
    } on TlsFailure catch (failure) {
      _fail(TlsException._of(failure));
    }
  }

  @override
  Future<RawSocket> close() async {
    shutdown(.both);
    return this;
  }

  @override
  void _release() {
    _session.close();
    _closeRaw();
  }

  /// Closes the raw socket once the library wrote its last.
  void _closeRaw() {
    // What the system did not take yet still has to go out.
    if (!_session.isBusy) _raw.close();
  }

  @override
  SocketMessage readMessage([int? count]) =>
      throw UnsupportedError('A secure socket has no messages');

  @override
  int sendMessage(
    List<SocketControlMessage> controlMessages,
    List<int> data, [
    int offset = 0,
    int? count,
  ]) => throw UnsupportedError('A secure socket has no messages');

  @override
  int get port => _raw.port;
  @override
  int get remotePort => _raw.remotePort;
  @override
  InternetAddress get address => _raw.address;

  @override
  InternetAddress get remoteAddress => switch (_host) {
    null => _raw.remoteAddress,
    final host => _Address((_raw.remoteAddress as _Address)._address, host),
  };

  @override
  bool setOption(SocketOption option, bool enabled) =>
      _raw.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) => _raw.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _raw.setRawOption(option);

  @override
  late final X509Certificate? peerCertificate = _Certificate._of(
    _session.certificate,
  );
  @override
  late final String? selectedProtocol;

  @override
  void renegotiate({
    bool useSessionCache = true,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
  }) {}
}
