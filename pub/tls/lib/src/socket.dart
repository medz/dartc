/// Connections of TLS over those of the system.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'connection.dart';
import 'failure.dart';
import 'identity.dart';
import 'roots.dart';
import 'system_trust.dart';

/// Decides about another side that [failure] speaks against, which sent
/// [certificates], its own first.
typedef BadCertificate = bool Function(
  TlsFailure failure,
  List<Uint8List> certificates,
);

/// A connection of TLS over a [Socket], to be used like one.
///
/// What the other side sends is a stream. It ends with an error, mostly a
/// [TlsFailure], if somebody may have cut the connection.
final class TlsSocket._(
  final Socket _socket,
  final TlsConnection _side,

  /// Whom to trust, or null for those that the system trusts, or if no client
  /// has to show who it is.
  final TlsRoots? _roots,
  final BadCertificate? _onBadCertificate,
  StreamSubscription<Uint8List>? subscription,
) extends Stream<Uint8List> implements Socket {
  /// Connects to [port] of [host], a name or an [InternetAddress], whose
  /// certificate has to be for that host and has to come from one of [roots].
  /// Without them, it is one that the system trusts.
  ///
  /// [onBadCertificate] may accept a certificate nevertheless. The client may
  /// speak one of [protocols], the best first. [keyLog] gets lines by which
  /// others can read the whole connection, for finding errors.
  static Future<TlsSocket> connect(
    Object host,
    int port, {
    TlsRoots? roots,
    BadCertificate? onBadCertificate,
    List<String> protocols = const [],
    TlsIdentity? identity,
    void Function(String line)? keyLog,
    Duration? timeout,
  }) {
    final task = startConnect(
      host,
      port,
      roots: roots,
      onBadCertificate: onBadCertificate,
      protocols: protocols,
      identity: identity,
      keyLog: keyLog,
    );
    final connected = task.then((task) => task.socket);
    if (timeout == null) return connected;
    return connected.timeout(
      timeout,
      onTimeout: () {
        task.then((task) => task.cancel()).ignore();
        throw SocketException('No connection after $timeout');
      },
    );
  }

  /// Does as [connect], and can be stopped before it is done.
  static Future<ConnectionTask<TlsSocket>> startConnect(
    Object host,
    int port, {
    TlsRoots? roots,
    BadCertificate? onBadCertificate,
    List<String> protocols = const [],
    TlsIdentity? identity,
    void Function(String line)? keyLog,
  }) async {
    final task = await Socket.startConnect(host, port);
    Socket? connected;
    var isCanceled = false;
    Future<TlsSocket> secured() async {
      final socket = connected = await task.socket;
      if (isCanceled) {
        socket.destroy();
        throw const SocketException('The connection was given up');
      }
      try {
        return await secure(
          socket,
          host: host,
          roots: roots,
          onBadCertificate: onBadCertificate,
          protocols: protocols,
          identity: identity,
          keyLog: keyLog,
        );
      } on Object {
        socket.destroy();
        rethrow;
      }
    }

    return ConnectionTask.fromSocket(secured(), () {
      isCanceled = true;
      connected == null ? task.cancel() : connected!.destroy();
    });
  }

  /// Goes on with TLS over [socket], which is connected to [host], also after
  /// both sides have agreed on it in another protocol. Whoever has listened to
  /// [socket] for that gives the [subscription], and uses neither again.
  ///
  /// The rest is as for [connect].
  static Future<TlsSocket> secure(
    Socket socket, {
    required Object host,
    StreamSubscription<Uint8List>? subscription,
    TlsRoots? roots,
    BadCertificate? onBadCertificate,
    List<String> protocols = const [],
    TlsIdentity? identity,
    void Function(String line)? keyLog,
  }) async {
    final client = TlsClient(
      host: host is InternetAddress ? host.host : host as String,
      protocols: protocols,
      identity: identity,
      keyLog: keyLog,
    );
    final secured = TlsSocket._(
      socket,
      client,
      roots,
      onBadCertificate,
      subscription,
    );
    return secured._opened.future;
  }

  /// Goes on with TLS over [socket], which a client connected to this side, that
  /// is [identity]. The [subscription] is as for [secure].
  ///
  /// The server chooses the first of [protocols] that the client may speak too.
  /// If both name some and have none in common, there is no connection.
  ///
  /// With [roots], the client has to show a certificate that comes from one of
  /// them, unless it [needsClient] not. [certificates] is then empty for who has
  /// none. [onBadCertificate] may accept another certificate nevertheless.
  static Future<TlsSocket> serve(
    Socket socket, {
    required TlsIdentity identity,
    StreamSubscription<Uint8List>? subscription,
    List<String> protocols = const [],
    TlsRoots? roots,
    bool needsClient = true,
    BadCertificate? onBadCertificate,
    void Function(String line)? keyLog,
  }) => TlsSocket._(
    socket,
    TlsServer(
      identity: identity,
      protocols: protocols,
      asksClient: roots != null,
      needsClient: roots != null && needsClient,
      authorities: roots,
      keyLog: keyLog,
    ),
    roots,
    onBadCertificate,
    subscription,
  )._opened.future;

  final _opened = Completer<TlsSocket>();

  /// What the other side says.
  late final _texts = StreamController<Uint8List>(
    sync: true,
    onListen: _work,
    onResume: _work,
    onCancel: _stopReading,
  );
  late final StreamSubscription<Uint8List> _input;

  /// What goes to the other side. It pauses while the system takes nothing more.
  late final _output = StreamController<Uint8List>(
    sync: true,
    onResume: _makeRoom,
  );
  late final Future<void> _sent;

  /// Completes when nothing more can be sent.
  final _done = Completer<void>();

  /// Tells those who wait that the system takes more, or that nothing does.
  Completer<void>? _room;

  late final _writer = _Writer(this);
  late final IOSink _sink = IOSink(_writer);

  var _isWorking = false, _reads = true, _isOver = false;

  /// Whether the system has not yet told if it trusts the server.
  var _asksSystem = false;

  /// Why nothing goes on, if something went wrong.
  Object? _error;

  this {
    _input = subscription ?? _socket.listen(null);
    _input
      ..onData((bytes) {
        _side.add(bytes);
        _work();
      })
      ..onError(_fail)
      ..onDone(() {
        _side.finish();
        _work();
      });
    while (_input.isPaused) {
      _input.resume();
    }
    _sent = _socket.addStream(_output.stream);
    _sent.catchError(_fail).ignore();
    // Whoever writes learns of errors by [flush], [close] and [done].
    _sink.done.ignore();
    _done.future.ignore();
    _send();
  }

  void _send() {
    if (_side.takeOutput() case final bytes?) _output.add(bytes);
  }

  void _makeRoom() {
    _room?.complete();
    _room = null;
  }

  /// Goes on with what arrived, as long as somebody wants it.
  void _work() {
    // Whoever gets a text may ask for more before this is done.
    if (_isWorking || _isOver || !_reads) return;
    _isWorking = true;
    try {
      while (_reads && !_isOver && (!_opened.isCompleted || !_texts.isPaused)) {
        final text = _side.read();
        final isOpen = _side.state == .open;
        if (isOpen && !_opened.isCompleted) _opened.complete(this);
        if (text != null) {
          _texts.add(text);
        } else if (_side.state != .judging || !_judge()) {
          break;
        }
      }
      if (_isOver) return;
      _send();
      if (_side.hasEnded) _stopReading();
      if (_reads) _wait();
    } on Object catch (error, trace) {
      _fail(error, trace);
    } finally {
      _isWorking = false;
    }
  }

  /// Lets the system keep what nobody wants yet.
  void _wait() {
    final waits = _asksSystem || _opened.isCompleted && _texts.isPaused;
    if (waits == _input.isPaused) return;
    waits ? _input.pause() : _input.resume();
  }

  /// Decides about the other side, or tells that the system still has to.
  bool _judge() {
    if (_asksSystem) return false;
    final now = DateTime.now(), roots = _roots;
    final answer = roots == null
        ? judgeAsSystem(_side, now: now)
        : _side.judge(roots, now: now);
    if (answer is! Future<TlsFailure?>) {
      _decide(answer);
      return true;
    }
    _asksSystem = true;
    answer
        .then((failure) {
          _asksSystem = false;
          if (_isOver) return;
          _decide(failure);
          _work();
        })
        .catchError(_fail);
    return false;
  }

  void _decide(TlsFailure? failure) {
    if (failure == null ||
        (_onBadCertificate?.call(failure, _side.certificates) ?? false)) {
      return _side.accept();
    }
    _side.reject(failure);
    throw failure;
  }

  /// Ends what comes from the other side.
  void _stopReading() {
    if (!_reads) return;
    _reads = false;
    _input.cancel();
    _texts.close();
    if (_side.isClosed) destroy();
  }

  /// Ends everything because of [error].
  void _fail(Object error, StackTrace trace) {
    if (_isOver) return;
    _error = error;
    // It may be an alert.
    _send();
    if (!_opened.isCompleted) {
      _opened.completeError(error, trace);
    } else if (_reads) {
      _texts.addError(error, trace);
    }
    destroy();
  }

  @override
  void destroy() {
    if (_isOver) return;
    _isOver = true;
    _side.abandon();
    _socket.destroy();
    _input.cancel();
    _texts.close();
    _output.close();
    _writer._stop?.call(_error ?? _over, StackTrace.current);
    _makeRoom();
    if (!_done.isCompleted) {
      _error == null ? _done.complete() : _done.completeError(_error!);
    }
    if (!_opened.isCompleted) {
      _opened.completeError(
        const SocketException('The connection was given up'),
      );
    }
  }

  /// Which of the protocols of the client the server chose, if any.
  String? get selectedProtocol => _side.protocol;

  /// The certificates of the other side, its own first.
  List<Uint8List> get certificates => _side.certificates;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List text)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _texts.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  void add(List<int> data) => _sink.add(data);
  @override
  Future<void> addStream(Stream<List<int>> stream) =>
      _sink.addStream(_writer.given = stream);
  @override
  void write(Object? object) => _sink.write(object);
  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      _sink.writeAll(objects, separator);
  @override
  void writeln([Object? object = '']) => _sink.writeln(object);
  @override
  void writeCharCode(int charCode) => _sink.writeCharCode(charCode);
  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      throw UnsupportedError('A socket cannot send errors');
  @override
  Future<void> flush() => _sink.flush();

  /// Tells the other side that nothing more follows, and sends nothing after
  /// that. What the other side still says can be read. With TLS 1.2 it says nothing more
  /// than its end.
  @override
  Future<void> close() => _sink.close();
  @override
  Future<void> get done => _done.future;
  @override
  Encoding get encoding => _sink.encoding;
  @override
  set encoding(Encoding value) => _sink.encoding = value;

  @override
  bool setOption(SocketOption option, bool enabled) =>
      _socket.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) =>
      _socket.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _socket.setRawOption(option);
  @override
  InternetAddress get address => _socket.address;
  @override
  InternetAddress get remoteAddress => _socket.remoteAddress;
  @override
  int get port => _socket.port;
  @override
  int get remotePort => _socket.remotePort;
}

const _over = SocketException('The connection is over');

/// Protects what goes to the other side, as fast as the system takes it.
final class _Writer(final TlsSocket _to) implements StreamConsumer<List<int>> {
  /// How much to protect before the system gets it.
  static const _part = 1 << 16;

  /// The stream that somebody gave to the socket. The sink makes others, and
  /// waits for each of them until it ends it itself.
  Stream<List<int>>? given;

  /// Ends the use of [given].
  void Function(Object error, StackTrace trace)? _stop;

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    final done = Completer<void>();
    late final StreamSubscription<List<int>> source;
    void stop(Object error, StackTrace trace) {
      if (done.isCompleted) return;
      source.cancel();
      done.completeError(error, trace);
    }

    source = stream.listen(
      (data) {
        final writes = _write(data is Uint8List ? data : .fromList(data));
        if (writes == null) return;
        source.pause();
        writes.then((_) => source.resume(), onError: stop);
      },
      onError: stop,
      onDone: done.complete,
    );
    final isGiven = identical(stream, given);
    if (isGiven) _stop = stop;
    try {
      await done.future;
    } finally {
      if (isGiven) given = _stop = null;
    }
    if (_to._error case final error?) throw error;
  }

  /// Writes [bytes]. Gives a future if that has to wait for the system, or
  /// cannot be done.
  Future<void>? _write(Uint8List bytes, [int start = 0]) {
    var at = start;
    try {
      while (at < bytes.length) {
        if (_to._isOver) throw _over;
        if (_to._output.isPaused) break;
        for (final end = at + _part; at < bytes.length && at < end;) {
          at += _to._side.write(Uint8List.sublistView(bytes, at));
        }
        _to._send();
      }
    } on Exception catch (error, trace) {
      _to._fail(error, trace);
      return Future.error(_to._error ?? error, trace);
    }
    if (!_to._output.isPaused) return null;
    return (_to._room ??= Completer()).future.then((_) => _write(bytes, at));
  }

  @override
  Future<void> close() async {
    if (_to._isOver) return _to.done;
    _to
      .._side.close()
      .._send()
      .._output.close();
    // Nobody tells that all is sent once the connection is over.
    await Future.any([_to._sent, _to.done]);
    if (!_to._reads) _to.destroy();
    if (_to._isOver) return _to.done;
    await _to._socket.close();
    if (!_to._done.isCompleted) _to._done.complete();
  }
}
