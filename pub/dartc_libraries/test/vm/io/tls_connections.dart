import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Whether both sides use `package:tls`, as on Android.
final _isOwn = const bool.fromEnvironment('dartc.tls.own') || !Platform.isMacOS;

/// What the documentation comments of dart:io say about how a secure connection
/// comes to be: its protocols, giving it up and what runs over it.
Future<void> main() async {
  // Unless all is done.
  exitCode = 1;
  final home = Directory.systemTemp.createTempSync();
  try {
    final files = Files(home.path);
    for (final (i, step) in [
      protocolsOfContexts, timeouts, cancellation, bufferedData, //
      secureWebSockets, thrownVerdicts, takenSockets, bothEnds, bothSides,
      if (_isOwn) cutResponses,
    ].indexed) {
      // Tells where an error comes from.
      stderr.writeln('Step $i');
      // One that waits for ever would leave no word of where.
      await step(files).timeout(const Duration(minutes: 1));
    }
  } on Object catch (error, stack) {
    stderr.writeln('$error\n$stack');
    exit(1);
  }
  home.deleteSync(recursive: true);
  exitCode = 0;
}

/// A certificate of this system, which it signed itself.
final class Files(final String home) {
  this {
    const arguments =
        'req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem '
        '-days 9 -subj /CN=localhost -addext '
        'subjectAltName=DNS:localhost,IP:127.0.0.1 '
        '-addext extendedKeyUsage=serverAuth';
    final result = Process.runSync(
      'openssl',
      arguments.split(' '),
      workingDirectory: home,
    );
    assert(result.exitCode == 0, '${result.stderr}');
  }

  SecurityContext server() => SecurityContext()
    ..useCertificateChain('$home/cert.pem')
    ..usePrivateKey('$home/key.pem');

  SecurityContext get client =>
      SecurityContext()..setTrustedCertificates('$home/cert.pem');
}

Future<bool> fails<T>(FutureOr<Object?> Function() body) async {
  try {
    await body();
  } on Object catch (error) {
    return error is T;
  }
  return false;
}

/// [SecurityContext.setAlpnProtocols] names the protocols of connections that
/// name none, for one side each.
Future<void> protocolsOfContexts(Files files) async {
  final server = files.server()
    ..setAlpnProtocols(['http/1.1', 'h3'], true)
    ..setAlpnProtocols(['h2'], false);
  final client = files.client
    ..setAlpnProtocols(['h2', 'http/1.1'], false)
    ..setAlpnProtocols(['h3'], true);
  for (final (offered, expected) in [
    (null, 'http/1.1'),
    // What a connection names counts instead.
    (['h3'], 'h3'),
    (<String>[], null),
  ]) {
    final listening = await SecureServerSocket.bind('127.0.0.1', 0, server);
    final accepted = listening.first;
    final socket = await SecureSocket.connect(
      'localhost',
      listening.port,
      context: client,
      supportedProtocols: offered,
    );
    final other = await accepted;
    // Secure Transport has no ALPN for servers.
    final chosen = Platform.isMacOS && !_isOwn ? null : expected;
    assert(socket.selectedProtocol == chosen, '${socket.selectedProtocol}');
    assert(other.selectedProtocol == chosen);
    socket.destroy();
    other.destroy();
  }
  // RFC 7301, 3.1: a name has 1 to 255 bytes. The list is limited too.
  for (final wrong in [
    [''],
    ['a' * 256],
    List.filled(32, 'a' * 255),
  ]) {
    for (final isServer in [true, false]) {
      assert(
        await fails<ArgumentError>(
          () => SecurityContext().setAlpnProtocols(wrong, isServer),
        ),
      );
    }
  }
  SecurityContext().setAlpnProtocols(List.filled(31, 'a' * 255), false);
}

/// A server that takes connections and never answers.
final class Silent._(final ServerSocket _listening) {
  static Future<Silent> bind() async =>
      Silent._(await ServerSocket.bind('127.0.0.1', 0));

  late final _connections = StreamIterator(_listening);

  int get port => _listening.port;

  /// The next connection, once its client spoke.
  Future<StreamIterator<Uint8List>> next() async {
    assert(await _connections.moveNext());
    final words = StreamIterator<Uint8List>(_connections.current);
    assert(await words.moveNext());
    return words;
  }

  /// Ends when the client of [words] closes its connection.
  static Future<void> closed(StreamIterator<Uint8List> words) async {
    try {
      while (await words.moveNext()) {}
    } on SocketException {
      // It can also reset it.
    }
  }

  Future<void> close() => _listening.close();
}

/// A connection that takes too long fails, and nothing of it stays open.
Future<void> timeouts(Files files) async {
  const short = Duration(milliseconds: 500);
  final silent = await Silent.bind();
  for (final connect in <Future<Object?> Function()>[
    () => SecureSocket.connect('127.0.0.1', silent.port, timeout: short),
    () => RawSecureSocket.connect('127.0.0.1', silent.port, timeout: short),
    () async {
      final client = HttpClient(context: files.client)
        ..findProxy = null
        ..connectionTimeout = short;
      try {
        return await client.getUrl(Uri.https('127.0.0.1:${silent.port}', '/'));
      } finally {
        client.close();
      }
    },
  ]) {
    final failed = fails<SocketException>(connect);
    final connection = await silent.next();
    assert(await failed);
    await Silent.closed(connection);
  }
  await silent.close();

  // One that is there in time stays.
  final listening = await SecureServerSocket.bind(
    '127.0.0.1',
    0,
    files.server(),
  );
  final accepted = listening.first;
  const long = Duration(seconds: 3);
  final socket = await SecureSocket.connect(
    'localhost',
    listening.port,
    context: files.client,
    timeout: long,
  );
  final other = await accepted;
  await Future<void>.delayed(long);
  socket.write('late');
  await socket.close();
  assert(await utf8.decodeStream(other) == 'late');
  other.destroy();
  // Nothing reads the other direction, so only this gives the connection up.
  // Until then the program would not end on macOS.
  socket.destroy();
}

/// An error of the callback about a certificate is that of the connection.
Future<void> thrownVerdicts(Files files) async {
  final server = await SecureServerSocket.bind('localhost', 0, files.server());
  server.listen((_) {}, onError: (_) {});
  bool refuse(X509Certificate certificate) => throw const FormatException();
  assert(
    await fails<FormatException>(
      () => SecureSocket.connect(
        'localhost',
        server.port,
        onBadCertificate: refuse,
      ),
    ),
  );
  final socket = await Socket.connect('localhost', server.port);
  assert(
    await fails<FormatException>(
      () => SecureSocket.secure(
        socket,
        host: 'localhost',
        onBadCertificate: refuse,
      ),
    ),
  );
  await server.close();
}

/// Nothing goes around the encryption through the socket that was made secure.
Future<void> takenSockets(Files files) async {
  final server = await SecureServerSocket.bind('localhost', 0, files.server());
  final accepted = server.first;
  final plain = await Socket.connect('localhost', server.port);
  final secure = await SecureSocket.secure(
    plain,
    host: 'localhost',
    context: files.client,
  );
  assert(await fails<StateError>(() => plain.add([0])));
  await plain.close();
  secure.write('text');
  await secure.close();
  final other = await accepted;
  assert(await utf8.decodeStream(other) == 'text');
  await other.close();
  secure.destroy();
}

/// Both sides end at once, so that one may send its notice of that to nobody.
Future<void> bothEnds(Files files) async {
  for (var i = 0; i < 20; i++) {
    final server = await SecureServerSocket.bind(
      'localhost',
      0,
      files.server(),
    );
    final accepted = server.first;
    final client = await RawSecureSocket.connect(
      'localhost',
      server.port,
      context: files.client,
    );
    client.listen((_) {});
    final socket = await accepted;
    final drained = socket.drain<void>();
    await Future.wait([client.close(), socket.close()]);
    await drained;
  }
}

/// The same context may be that of a server and of a client.
Future<void> bothSides(Files files) async {
  final context = files.client;
  final lacking = await SecureServerSocket.bind('localhost', 0, context);
  final refused = fails<TlsException>(() => lacking.first);
  Future<SecureSocket> connect(int port) =>
      SecureSocket.connect('localhost', port, context: context);
  // Some systems tell only that the server closed before it had read all.
  assert(await fails<IOException>(() => connect(lacking.port)));
  assert(await refused);
  final server = await SecureServerSocket.bind('localhost', 0, files.server());
  final accepted = server.first;
  final (socket, other) = await (connect(server.port), accepted).wait;
  socket.destroy();
  other.destroy();
}

/// RFC 9112, 9.8: only the word of the server tells that a response is whole
/// that has no length.
Future<void> cutResponses(Files files) async {
  final server = await SecureServerSocket.bind('localhost', 0, files.server());
  server.listen((socket) async {
    await socket.first;
    socket.write('HTTP/1.1 200 OK\r\n\r\nhalf');
    await socket.close();
    socket.destroy();
  });
  final relay = await ServerSocket.bind('localhost', 0);
  relay.listen((socket) async {
    final other = await Socket.connect('localhost', server.port);
    other.addStream(socket).ignore();
    await socket.addStream(withoutEnd(other));
    await socket.close();
    other.destroy();
  });
  final client = HttpClient(context: files.client);
  Future<String> get(int port) async {
    final request = await client.getUrl(.https('localhost:$port'));
    return utf8.decodeStream(await request.close());
  }

  // Secure Transport says it only to a client that ended itself.
  if (!Platform.isMacOS || _isOwn) assert(await get(server.port) == 'half');
  assert(await fails<HttpException>(() => get(relay.port)));
  client.close();
  await relay.close();
  await server.close();
}

/// The records of TLS 1.3 in [bytes] but for the last, whose length no other
/// has.
Stream<List<int>> withoutEnd(Stream<List<int>> bytes) async* {
  const end = 19;
  final waiting = <int>[];
  await for (final part in bytes) {
    waiting.addAll(part);
    while (waiting.length >= 5) {
      final length = waiting[3] << 8 | waiting[4];
      if (waiting.length < 5 + length) break;
      if (length != end) yield waiting.sublist(0, 5 + length);
      waiting.removeRange(0, 5 + length);
    }
  }
}

Future<void> cancellation(Files files) async {
  final silent = await Silent.bind();
  // In the middle of the handshake.
  for (final start in <Future<ConnectionTask<Object>> Function()>[
    () => SecureSocket.startConnect('127.0.0.1', silent.port),
    () => RawSecureSocket.startConnect('127.0.0.1', silent.port),
  ]) {
    final task = await start();
    final failed = fails<SocketException>(() => task.socket);
    final connection = await silent.next();
    task.cancel();
    assert(await failed);
    await Silent.closed(connection);
  }
  // Before there is a connection.
  final task = await SecureSocket.startConnect('127.0.0.1', silent.port);
  final failed = fails<SocketException>(() => task.socket);
  task.cancel();
  assert(await failed);
  await silent.close();
}

/// A server can read the first bytes of a client before it decides to make the
/// connection secure.
Future<void> bufferedData(Files files) async {
  Future<void> talk(
    int port,
    Future<Stream<List<int>>> secured,
    void Function(String words) answer,
  ) async {
    final socket = await SecureSocket.connect(
      'localhost',
      port,
      context: files.client,
    );
    socket.write('question');
    await socket.flush();
    final words = StreamIterator(await secured);
    assert(await words.moveNext());
    answer(utf8.decode(words.current));
    assert(utf8.decode(await socket.first) == 'question?');
    socket.destroy();
  }

  // All that came at first.
  final listening = await ServerSocket.bind('127.0.0.1', 0);
  SecureSocket? server;
  Future<SecureSocket> secure() async {
    final socket = await listening.first;
    final first = Completer<Uint8List>();
    late final StreamSubscription<Uint8List> words;
    words = socket.listen((data) {
      words.pause();
      first.complete(data);
    });
    final data = await first.future;
    // The type of a handshake record.
    assert(data.first == 22);
    return server = await SecureSocket.secureServer(
      socket,
      files.server(),
      bufferedData: data,
    );
  }

  await talk(listening.port, secure(), (words) => server!.write('$words?'));
  server!.destroy();
  await listening.close();

  // Only the head of the first record, so that the rest comes from the socket.
  final raw = await RawServerSocket.bind('127.0.0.1', 0);
  final upgraded = Completer<RawSecureSocket>();
  raw.first.then((socket) {
    late final StreamSubscription<RawSocketEvent> events;
    final head = <int>[];
    events = socket.listen((event) {
      if (event != .read) return;
      head.addAll(socket.read(5 - head.length) ?? const []);
      if (head.length < 5) return;
      socket.readEventsEnabled = false;
      upgraded.complete(
        RawSecureSocket.secureServer(
          socket,
          files.server(),
          subscription: events,
          bufferedData: head,
        ),
      );
    });
  });
  RawSecureSocket? other;
  await talk(
    raw.port,
    upgraded.future.then((socket) {
      other = socket;
      return socket.where((event) => event == .read).map((_) => socket.read()!);
    }),
    (words) => other!.write(utf8.encode('$words?')),
  );
  await other!.close();
  await raw.close();
}

/// A web socket of `wss` is one over a secure connection.
Future<void> secureWebSockets(Files files) async {
  final server = await HttpServer.bindSecure('127.0.0.1', 0, files.server());
  server.listen((request) async {
    assert(request.certificate == null);
    final webSocket = await WebSocketTransformer.upgrade(request);
    await webSocket.addStream(webSocket);
    await webSocket.close(4001, 'bye');
  });
  final url = 'wss://localhost:${server.port}/';
  HttpClient client(SecurityContext context) =>
      HttpClient(context: context)..findProxy = null;

  final trusting = client(files.client);
  final webSocket = await WebSocket.connect(url, customClient: trusting);
  // More than a record holds.
  final data = Uint8List.fromList([for (var i = 0; i < 100000; i++) i & 0xff]);
  webSocket
    ..add('hello')
    ..add(data);
  var count = 0;
  await for (final Object? message in webSocket) {
    if (count++ == 0) {
      assert(message == 'hello');
    } else {
      assert('$message' == '$data');
      webSocket.close().ignore();
    }
  }
  assert(count == 2);
  trusting.close();

  final doubting = client(SecurityContext());
  assert(
    await fails<CertificateException>(
      () => WebSocket.connect(url, customClient: doubting),
    ),
  );
  doubting.close(force: true);
  await server.close();
}
