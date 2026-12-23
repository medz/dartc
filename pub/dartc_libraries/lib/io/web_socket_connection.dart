part of 'io.dart';

/// A web socket over a socket on which both sides agreed on it.
// ignore: use_super_parameters, the field tells more than that of the sink
final class _WebSocket._(
  final Socket _socket,
  @override final String? protocol,
  final _FrameWriter _writer,
  final bool _isServer,
  final _Deflate? _deflate,
  @override final String extensions,
  final int _most,
) extends _Sink<dynamic> with Stream<dynamic> implements WebSocket {
  new(
    Socket socket,
    String? protocol, {
    required bool isServer,
    required _Deflate? deflate,
    required String extensions,
    required int most,
  }) : this._(
         socket,
         protocol,
         _FrameWriter(socket, deflate, isServer ? null : Random.secure()),
         isServer,
         deflate,
         extensions,
         most,
       );

  this : super(_writer) {
    _writer
      .._onClose = _say
      .._delivery.then<void>((_) {}, onError: (_) => _lost());
    _socket.done.ignore();
    _done.future.ignore();
    _input.pause();
  }

  late final _reader = _FrameReader(_isServer, _deflate, _most, _handle);
  late final StreamSubscription<Uint8List> _input = _socket.listen(
    _take,
    onError: (_) => _lost(),
    onDone: _lost,
  );

  late final _messages = StreamController<dynamic>(
    onListen: _update,
    onPause: _update,
    onResume: _update,
    onCancel: _drop,
    sync: true,
  );

  /// Whether nobody takes the messages.
  var _drops = false;

  // Whether the sides said that they close.
  var _saidClose = false;
  var _heardClose = false;
  final _over = Completer<void>();

  /// How long the other side has to end the connection.
  static const _patience = Duration(seconds: 5);
  Timer? _limit;

  @override
  int? get closeCode => _closeCode;
  int? _closeCode;
  @override
  String? get closeReason => _closeReason;
  String? _closeReason;

  // What to tell the other side.
  int? _ownCode;
  String _ownReason = '';

  @override
  int get readyState => _over.isCompleted
      ? WebSocket.closed
      : _isClosed || _saidClose
      ? WebSocket.closing
      : WebSocket.open;

  /// Reads only if somebody waits for messages or for the answer to a frame.
  void _update() {
    final reads =
        _drops ||
        _saidClose ||
        _pingInterval != null ||
        _messages.hasListener && !_messages.isPaused;
    if (reads == _input.isPaused) reads ? _input.resume() : _input.pause();
  }

  void _drop() {
    _drops = true;
    _update();
  }

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _messages.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  void _take(Uint8List data) {
    // Nothing counts after the other side said that it closes.
    if (_heardClose) return;
    try {
      _reader.add(data);
    } on _WebSocketFailure catch (failure) {
      _heardClose = true;
      _closeCode = failure.code;
      _closeReason = failure.reason;
      _ownCode = failure.code;
      _ownReason = failure.reason;
      _part();
    }
  }

  void _handle(int opcode, Object content) {
    if (_heardClose) return;
    switch (opcode) {
      case _Opcode.ping:
        if (!_saidClose) _writer.send(_Opcode.pong, content as Uint8List);
      case _Opcode.pong:
        _ping();
      case _Opcode.close:
        _hearClose(content as Uint8List);
      case _:
        if (!_drops) _messages.add(content);
    }
  }

  void _hearClose(Uint8List content) {
    var code = WebSocketStatus.noStatusReceived;
    _closeReason = '';
    if (content.isNotEmpty) {
      code = content.length < 2 ? 0 : content[0] << 8 | content[1];
      if (!_isSendable(code)) _FrameReader._fail('Invalid close frame');
      _closeReason = _FrameReader._textFrom(Uint8List.sublistView(content, 2));
      _ownCode ??= code;
    }
    _closeCode = code;
    _heardClose = true;
    _part();
  }

  /// Whether a side can close with [code].
  static bool _isSendable(int code) =>
      code >= 1000 && code < 1015 && (code < 1004 || code > 1006) ||
      code >= 3000 && code < 5000;

  /// Tells the other side that nothing more comes.
  Future<void> _say() {
    if (!_saidClose) {
      _saidClose = true;
      final code = _ownCode;
      _writer.send(_Opcode.close, [
        if (code != null) ...[
          code >> 8,
          code & 0xff,
          ...utf8.encode(_ownReason),
        ],
      ]);
      _limit ??= Timer(_patience, _lost);
      _update();
    }
    return _over.future;
  }

  /// Ends the connection after the other side said that it closes. The server
  /// is the first to do so.
  void _part() {
    _say();
    _messages.close();
    _writer.finish().then((_) async {
      await _socket.close();
      if (_isServer) _lost();
    }).ignore();
  }

  /// The connection is over.
  void _lost() {
    if (_over.isCompleted) return;
    _closeCode ??= WebSocketStatus.abnormalClosure;
    _limit?.cancel();
    _pings?.cancel();
    _heardClose = _saidClose = true;
    _over.complete();
    if (!_done.isCompleted) _done.complete();
    _messages.close();
    _writer.finish().ignore();
    _socket.destroy();
  }

  Timer? _pings;
  Duration? _pingInterval;

  @override
  Duration? get pingInterval => _pingInterval;
  @override
  set pingInterval(Duration? interval) {
    _pingInterval = interval;
    _ping();
    _update();
  }

  /// Sends a ping after the interval, and closes if no pong comes within
  /// another.
  void _ping() {
    _pings?.cancel();
    final interval = _pingInterval;
    if (interval == null || _saidClose) return;
    _pings = Timer(interval, () {
      if (_saidClose) return;
      _writer.send(_Opcode.ping, const []);
      _pings = Timer(interval, () {
        _ownCode = _closeCode = WebSocketStatus.goingAway;
        _say();
        _lost();
      });
    });
  }

  @override
  void add(data) {
    if (data is! String && data is! List<int>) {
      throw ArgumentError.value(data, 'data', 'Neither a text nor bytes');
    }
    super.add(data);
  }

  @override
  void addUtf8Text(List<int> bytes) => super.add(_EncodedText(bytes));

  @override
  Future close([int? code, String? reason]) {
    if (code != null && !_isSendable(code)) {
      throw WebSocketException('Nobody can close with the code $code');
    }
    if (reason != null && utf8.encode(reason).length > 123) {
      throw WebSocketException('The reason is too long: $reason');
    }
    if (!_isClosed && !_saidClose) {
      _ownCode =
          code ?? (reason == null ? null : WebSocketStatus.normalClosure);
      _ownReason = reason ?? '';
    }
    super.close().ignore();
    return _over.future;
  }
}

/// A text of which the bytes are given.
final class const _EncodedText(final List<int> bytes);

/// Writes messages, and lets them wait while the socket takes nothing.
final class _FrameWriter(
  final Socket _socket,
  final _Deflate? _deflate,

  /// What the masks of a client come from.
  final Random? _random,
) implements StreamConsumer<dynamic> {
  /// Called when all messages were given.
  late final Future<void> Function() _onClose;

  late final _out = StreamController<List<int>>(
    onPause: () => _source?.pause(),
    onResume: () => _source?.resume(),
    sync: true,
  );
  late final Future<void> _delivery = _socket.addStream(_out.stream);

  StreamSubscription<dynamic>? _source;
  Completer<void>? _added;

  void send(int opcode, List<int> content, {bool isCompressed = false}) {
    if (_out.isClosed) return;
    _out.add(
      _frameOf(
        opcode,
        content,
        mask: _random?.nextInt(1 << 32),
        isCompressed: isCompressed,
      ),
    );
  }

  void _write(dynamic data) {
    final (opcode, content) = switch (data) {
      final String text => (_Opcode.text, utf8.encode(text)),
      final _EncodedText text => (_Opcode.text, text.bytes),
      _ => (_Opcode.binary, data as List<int>),
    };
    final deflate = _deflate;
    send(
      opcode,
      deflate == null ? content : deflate.deflate(content),
      isCompressed: deflate != null,
    );
  }

  @override
  Future<void> addStream(Stream<dynamic> stream) {
    if (_out.isClosed) return Future.value();
    final added = _added = Completer();
    _source = stream.listen(
      _write,
      onError: (Object error, StackTrace trace) {
        final added = _leave();
        added?.completeError(error, trace);
      },
      onDone: () => _leave()?.complete(),
    );
    if (_out.hasListener && _out.isPaused) _source?.pause();
    return added.future;
  }

  /// Stops the current stream.
  Completer<void>? _leave() {
    final added = _added;
    _source?.cancel().ignore();
    _source = _added = null;
    return added;
  }

  @override
  Future<void> close() => _onClose();

  /// Completes when the socket has all, and takes no more.
  Future<void> finish() {
    _leave()?.complete();
    if (!_out.isClosed) _out.close();
    return _delivery;
  }
}
