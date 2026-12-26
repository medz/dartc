/// Servers of TLS over the sockets of the system.
library;

import 'dart:async';
import 'dart:io';

import 'identity.dart';
import 'roots.dart';
import 'socket.dart';

/// The connections of TLS that clients make to a port. Each is a [TlsSocket].
///
/// A client with which there is no connection is not in the stream, since the
/// server has to go on with the others.
///
/// `HttpServer.listenOn` takes this. It only knows a `SecureSocket` as secure,
/// so `HttpRequest.requestedUri` begins with `http:` there, and
/// `HttpRequest.certificate` is null.
final class TlsServerSocket._(
  final ServerSocket _listener,
  final Future<TlsSocket> Function(Socket socket) _serve,
  final Duration _patience,
  final void Function(Object error, StackTrace trace)? _onFailure,
) extends Stream<Socket> implements ServerSocket {
  /// Waits for clients at [port] of [address], or at any port if that is zero.
  ///
  /// [onFailure] learns why there is no connection with a client, also if it
  /// says nothing for as long as [patience]. The names of the parameters from
  /// [backlog] to [shared] mean what they do for [ServerSocket.bind], and the
  /// others what they do for [TlsSocket.serve].
  static Future<TlsServerSocket> bind(
    Object address,
    int port, {
    required TlsIdentity identity,
    List<String> protocols = const [],
    TlsRoots? roots,
    bool needsClient = true,
    BadCertificate? onBadCertificate,
    void Function(String line)? keyLog,
    void Function(Object error, StackTrace trace)? onFailure,
    Duration patience = const Duration(seconds: 30),
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  }) async => TlsServerSocket._(
    await ServerSocket.bind(
      address,
      port,
      backlog: backlog,
      v6Only: v6Only,
      shared: shared,
    ),
    (socket) => TlsSocket.serve(
      socket,
      identity: identity,
      protocols: protocols,
      roots: roots,
      needsClient: needsClient,
      onBadCertificate: onBadCertificate,
      keyLog: keyLog,
    ),
    patience,
    onFailure,
  );

  /// The clients that said nothing wrong yet.
  final _waiting = <Socket>{};
  late final StreamSubscription<Socket> _input;
  late final StreamController<Socket> _connections = StreamController(
    onListen: () => _input = _listener.listen(
      _open,
      onError: _connections.addError,
      onDone: _connections.close,
    ),
    onPause: () => _input.pause(),
    onResume: () => _input.resume(),
    onCancel: () {
      _abandon();
      return _input.cancel();
    },
  );

  Future<void> _open(Socket socket) async {
    _waiting.add(socket);
    final timer = Timer(_patience, socket.destroy);
    try {
      final connection = await _serve(socket);
      _connections.isClosed || !_connections.hasListener
          ? connection.destroy()
          : _connections.add(connection);
    } on Exception catch (error, trace) {
      socket.destroy();
      _onFailure?.call(error, trace);
    } finally {
      timer.cancel();
      _waiting.remove(socket);
    }
  }

  void _abandon() {
    for (final socket in _waiting) {
      socket.destroy();
    }
  }

  @override
  StreamSubscription<Socket> listen(
    void Function(Socket connection)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _connections.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  /// Takes no more clients. The connections that there are go on.
  @override
  Future<ServerSocket> close() async {
    _abandon();
    await _listener.close();
    return this;
  }

  @override
  InternetAddress get address => _listener.address;
  @override
  int get port => _listener.port;
}
