import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_libraries/digests.dart' show sha1;
import 'package:dartc_libraries/tls/tls.dart';

/// Whether both sides use `package:tls`, as on Android.
const _isOwn = bool.fromEnvironment('dartc.tls.own');

/// What the documentation comments of dart:io say about secure connections,
/// against the program `openssl` too.
Future<void> main() async {
  // Unless all is done.
  exitCode = 1;
  final home = Directory.systemTemp.createTempSync();
  try {
    final files = Files(home.path);
    for (final (i, step) in [
      conversation, formats, rejection, protocols, rawEvents, upgrade, //
      clientCertificates, otherSides, large, otherLibrary,
    ].indexed) {
      // Tells where an error comes from.
      stderr.writeln('Step $i');
      await step(files);
    }
  } finally {
    home.deleteSync(recursive: true);
  }
  exitCode = 0;
}

/// Certificates of an authority for this system.
final class Files(final String home) {
  this {
    File('$home/names').writeAsStringSync(
      'subjectAltName=DNS:localhost,IP:127.0.0.1\n'
      'extendedKeyUsage=serverAuth,clientAuth\n',
    );
    File('$home/ca').writeAsStringSync('basicConstraints=critical,CA:TRUE\n');
    run(
      'req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.pem -days 9 '
      '-subj /CN=Authority',
    );
    run(
      'req -newkey rsa:2048 -nodes -keyout rsa.key -out rsa.csr '
      '-subj /C=DE/O=Test/CN=localhost',
    );
    sign('rsa');
    // An authority that nobody else knows stands behind this one.
    run(
      'req -newkey rsa:2048 -nodes -keyout middle.key -out middle.csr '
      '-subj /CN=Middle',
    );
    sign('middle', names: 'ca');
    run('ecparam -name prime256v1 -genkey -noout -out ec.key');
    run('req -new -key ec.key -out ec.csr -subj /CN=localhost');
    sign('ec', by: 'middle');
    File('$home/ec.pem').writeAsStringSync(
      File('$home/middle.pem').readAsStringSync(),
      mode: .append,
    );
    run('pkcs8 -topk8 -in rsa.key -out secret.key -passout pass:secret');
    run('pkcs8 -topk8 -in rsa.key -out empty.key -passout pass:');
    run(
      'pkcs12 -export -in rsa.pem -inkey rsa.key -certfile ca.pem -keypbe '
      'aes-256-cbc -certpbe aes-256-cbc -out rsa.p12 -passout pass:secret',
    );
    run(
      'pkcs12 -export -in rsa.pem -inkey rsa.key -certfile ca.pem -keypbe '
      'PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -out old.p12 -passout pass:secret',
    );
  }

  void run(String arguments) {
    final result = Process.runSync(
      'openssl',
      arguments.split(' '),
      workingDirectory: home,
    );
    assert(result.exitCode == 0, '$arguments: ${result.stderr}');
  }

  void sign(String name, {String by = 'ca', String names = 'names'}) => run(
    'x509 -req -in $name.csr -CA $by.pem -CAkey $by.key -CAcreateserial '
    '-days 9 -extfile $names -out $name.pem',
  );

  SecurityContext server([String name = 'rsa']) => SecurityContext()
    ..useCertificateChain('$home/$name.pem')
    ..usePrivateKey('$home/$name.key');

  SecurityContext get client =>
      SecurityContext()..setTrustedCertificates('$home/ca.pem');
}

Future<bool> fails<T>(FutureOr<Object?> Function() body) async {
  try {
    await body();
  } on Object catch (error) {
    return error is T;
  }
  return false;
}

/// Connects to a server that sends back what it gets, and checks that it does.
Future<SecureSocket> echo(
  SecurityContext server,
  SecurityContext client, {
  Object host = 'localhost',
}) async {
  final listening = await SecureServerSocket.bind('127.0.0.1', 0, server);
  listening.listen(
    (socket) => socket.addStream(socket).then((_) => socket.close()),
    onError: (Object _) {},
  );
  try {
    final socket = await SecureSocket.connect(
      host,
      listening.port,
      context: client,
    );
    socket.write('hello');
    await socket.flush();
    socket.write(' there');
    unawaited(socket.close());
    assert(await utf8.decodeStream(socket) == 'hello there');
    await socket.done;
    return socket;
  } finally {
    await listening.close();
  }
}

Future<void> conversation(Files files) async {
  for (final name in ['rsa', 'ec']) {
    final server = files.server(name);
    await echo(server, files.client);
    final socket = await echo(
      server,
      files.client,
      host: InternetAddress.loopbackIPv4,
    );
    final certificate = socket.peerCertificate!;
    if (name == 'rsa') {
      assert(certificate.subject == '/C=DE/O=Test/CN=localhost');
      assert(certificate.issuer == '/CN=Authority');
    }
    final now = DateTime.now();
    assert(!certificate.startValidity.isAfter(now));
    assert(certificate.endValidity.difference(now).inDays == 8);
    final pem = File('${files.home}/$name.pem').readAsLinesSync().join('\n');
    assert('$pem\n'.startsWith(certificate.pem));
    assert('${certificate.sha1}' == '${sha1(certificate.der)}');
  }
}

Future<void> formats(Files files) async {
  final secret = SecurityContext()
    ..useCertificateChain('${files.home}/rsa.pem')
    ..usePrivateKey('${files.home}/secret.key', password: 'secret');
  await echo(secret, files.client);
  // The password is empty.
  SecurityContext().usePrivateKey('${files.home}/empty.key');
  for (final name in ['rsa', 'old']) {
    final bundle = File('${files.home}/$name.p12').readAsBytesSync();
    // Some programs mark the end of a value instead of telling its length.
    final marked = [0x30, 0x80, ...bundle.skip(4), 0, 0];
    await echo(
      SecurityContext()
        ..useCertificateChainBytes(bundle, password: 'secret')
        ..usePrivateKeyBytes(marked, password: 'secret'),
      files.client,
    );
  }
  for (final wrong in <void Function(SecurityContext)>[
    (c) => c.usePrivateKey('${files.home}/secret.key', password: 'other'),
    (c) => c.usePrivateKey('${files.home}/rsa.p12', password: 'other'),
    (c) => c.usePrivateKey('${files.home}/rsa.pem'),
    (c) => c.useCertificateChainBytes(const [1, 2, 3]),
    (c) => c.setTrustedCertificates('${files.home}/rsa.key'),
  ]) {
    assert(await fails<TlsException>(() => wrong(SecurityContext())));
  }
  // The key of another certificate.
  final mixed = SecurityContext()
    ..useCertificateChain('${files.home}/rsa.pem')
    ..usePrivateKey('${files.home}/ec.key');
  assert(await fails<IOException>(() => echo(mixed, files.client)));
}

Future<void> rejection(Files files) async {
  final server = files.server();
  assert(
    await fails<CertificateException>(() => echo(server, SecurityContext())),
  );
  assert(
    await fails<CertificateException>(
      () => echo(server, SecurityContext.defaultContext),
    ),
  );
  final listening = await SecureServerSocket.bind('127.0.0.1', 0, server);
  final failures = <Object>[];
  final accepted = <SecureSocket>[];
  listening.listen(accepted.add, onError: failures.add);

  // The certificate is right, but for another name.
  final raw = await Socket.connect('127.0.0.1', listening.port);
  assert(
    await fails<CertificateException>(
      () =>
          SecureSocket.secure(raw, host: 'example.com', context: files.client),
    ),
  );
  // The program decides about what is not trusted.
  for (final accepts in [true, false]) {
    X509Certificate? asked;
    final connecting = SecureSocket.connect(
      '127.0.0.1',
      listening.port,
      context: SecurityContext(),
      onBadCertificate: (certificate) {
        asked = certificate;
        return accepts;
      },
    );
    if (accepts) {
      (await connecting).destroy();
    } else {
      assert(await fails<CertificateException>(() => connecting));
    }
    assert(asked!.subject.endsWith('/CN=localhost'));
  }
  // Somebody who does not know the protocol.
  final plain = await Socket.connect('127.0.0.1', listening.port);
  plain.write('GET / HTTP/1.0\r\n\r\n');
  await plain.drain<void>();
  plain.destroy();
  assert(failures.whereType<HandshakeException>().isNotEmpty);
  await listening.close();

  final silent = await ServerSocket.bind('127.0.0.1', 0);
  silent.listen((socket) => socket.destroy());
  assert(
    await fails<IOException>(
      () => SecureSocket.connect('127.0.0.1', silent.port),
    ),
  );
  await silent.close();
}

Future<void> protocols(Files files) async {
  for (final (offered, expected) in [
    // Secure Transport has no ALPN for servers.
    (['h2', 'http/1.1'], Platform.isMacOS && !_isOwn ? null : 'http/1.1'),
    (['other'], null),
    (null, null),
  ]) {
    final listening = await SecureServerSocket.bind(
      '127.0.0.1',
      0,
      files.server(),
      supportedProtocols: ['http/1.1', 'h3'],
    );
    final accepted = listening.first;
    final socket = await SecureSocket.connect(
      'localhost',
      listening.port,
      context: files.client,
      supportedProtocols: offered,
    );
    final other = await accepted;
    assert(socket.selectedProtocol == expected);
    assert(other.selectedProtocol == expected);
    assert(other.peerCertificate == null);
    socket.destroy();
    other.destroy();
  }
}

/// [RawSocketEvent] declares its events for a [RawSecureSocket] too.
Future<void> rawEvents(Files files) async {
  final listening = await RawSecureServerSocket.bind(
    '127.0.0.1',
    0,
    files.server(),
  );
  final connecting = RawSecureSocket.connect(
    'localhost',
    listening.port,
    context: files.client,
  );
  final events = await Future.wait([
    for (final socket in await Future.wait([connecting, listening.first]))
      socket.map((event) {
        if (event == .write) socket.shutdown(SocketDirection.send);
        return event;
      }).toList(),
  ]);
  const all =
      '[RawSocketEvent.write, RawSocketEvent.readClosed, '
      'RawSocketEvent.closed]';
  assert('${events[0]}' == all && '${events[1]}' == all);
  await listening.close();
}

/// A connection becomes secure after some words.
Future<void> upgrade(Files files) async {
  final listening = await ServerSocket.bind('127.0.0.1', 0);
  final server = listening.first.then((socket) async {
    socket.write('OK');
    await socket.flush();
    final secured = Completer<SecureSocket>();
    late final StreamSubscription<Uint8List> words;
    words = socket.listen((data) {
      words.pause();
      assert(utf8.decode(data.sublist(0, 5)) == 'START');
      // Before the call that hands the words over returns.
      final rest = data.sublist(5);
      secured.complete(
        SecureSocket.secureServer(socket, files.server(), bufferedData: rest),
      );
    });
    final secure = await secured.future;
    assert(
      await fails<SocketException>(() => socket.setOption(.tcpNoDelay, true)),
    );
    secure.write('secret');
    await secure.close();
    await secure.drain<void>();
  });
  final socket = await Socket.connect('localhost', listening.port);
  socket.write('START');
  final answer = Completer<Uint8List>();
  late final StreamSubscription<Uint8List> words;
  words = socket.listen((data) {
    words.pause();
    answer.complete(data);
  });
  assert(utf8.decode(await answer.future) == 'OK');
  final secure = await SecureSocket.secure(socket, context: files.client);
  assert(secure.remoteAddress.host == 'localhost');
  assert(await utf8.decodeStream(secure) == 'secret');
  await secure.close();
  await server;
}

Future<void> clientCertificates(Files files) async {
  final server = files.server()
    ..setTrustedCertificates('${files.home}/ca.pem')
    ..setClientAuthorities('${files.home}/ca.pem');
  final withCertificate = files.server('ec')
    ..setTrustedCertificates('${files.home}/ca.pem');
  for (final (client, requires) in [
    (withCertificate, true),
    (files.client, false),
    (files.client, true),
  ]) {
    final listening = await SecureServerSocket.bind(
      '127.0.0.1',
      0,
      server,
      requestClientCertificate: true,
      requireClientCertificate: requires,
    );
    final accepted = listening.first;
    final fits = !requires || identical(client, withCertificate);
    if (!fits) accepted.ignore();
    // Whether the client still notices depends on the version of TLS.
    final socket = await SecureSocket.connect(
      'localhost',
      listening.port,
      context: client,
    ).then<SecureSocket?>((socket) => socket, onError: (Object _) => null);
    if (fits) {
      final other = await accepted;
      final subject = other.peerCertificate?.subject;
      assert(
        subject ==
            (identical(client, withCertificate) ? '/CN=localhost' : null),
      );
      other.destroy();
    } else {
      assert(await fails<TlsException>(() => accepted));
    }
    socket?.destroy();
  }
}

/// The program `openssl` as the other side.
Future<void> otherSides(Files files) async {
  final free = await ServerSocket.bind('127.0.0.1', 0);
  final port = free.port;
  await free.close();
  final server = await Process.start('openssl', [
    's_server',
    ...['-accept', '$port', '-cert', 'rsa.pem', '-key', 'rsa.key'],
    // It sends each line back with its characters turned around.
    ...['-alpn', 'http/1.1,h3', '-quiet', '-naccept', '1', '-rev'],
  ], workingDirectory: files.home);
  SecureSocket? socket;
  while (socket == null) {
    try {
      socket = await SecureSocket.connect(
        'localhost',
        port,
        context: files.client,
        supportedProtocols: ['h2', 'http/1.1'],
      );
    } on SocketException {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }
  assert(socket.selectedProtocol == 'http/1.1');
  socket.writeln('from us');
  await socket.flush();
  assert(utf8.decode(await socket.first).trimRight() == 'su morf');
  await socket.close();
  // The server ends with its only connection.
  await server.exitCode;

  final listening = await SecureServerSocket.bind(
    '127.0.0.1',
    0,
    files.server(),
  );
  final accepted = listening.first;
  final client = await Process.start('openssl', [
    's_client',
    ...['-connect', '127.0.0.1:${listening.port}', '-CAfile', 'ca.pem'],
    '-quiet',
  ], workingDirectory: files.home);
  final other = await accepted;
  client.stdin.writeln('question');
  await client.stdin.close();
  other.write('answer');
  final question = await other.first;
  assert(utf8.decode(question).trimRight() == 'question');
  await other.close();
  assert((await utf8.decodeStream(client.stdout)).endsWith('answer'));
  client.kill();
  await client.exitCode;
  other.destroy();
}

/// More than a record and the system hold, both ways at once.
Future<void> large(Files files) async {
  final listening = await SecureServerSocket.bind(
    '127.0.0.1',
    0,
    files.server(),
  );
  listening.listen(
    (socket) => socket.addStream(socket).then((_) => socket.close()),
  );
  final socket = await SecureSocket.connect(
    'localhost',
    listening.port,
    context: files.client,
  );
  final data = Uint8List.fromList([
    for (var i = 0; i < 2000000; i++) i * 7 ^ i >> 9,
  ]);
  socket.add(data);
  unawaited(socket.close());
  var at = 0;
  await for (final part in socket) {
    for (final byte in part) {
      assert(byte == data[at++]);
    }
  }
  assert(at == data.length);
  await listening.close();
}

/// The library of Linux talks to those of this system, without a network.
Future<void> otherLibrary(Files files) async {
  const places = ['/opt/homebrew/lib', '/usr/local/lib'];
  final found = places.where((path) => File('$path/libssl.dylib').existsSync());
  if (found.isEmpty) return;
  final place = found.first;
  final other = OpenSsl.load(
    ssl: '$place/libssl.dylib',
    crypto: '$place/libcrypto.dylib',
  )!;
  assert(other.abilities(isServer: true)!.newest == .tls13);
  Uint8List read(String name) =>
      PemPart.parse(File('${files.home}/$name').readAsStringSync()).first.data;
  final (chain, key) = readBundle(
    File('${files.home}/rsa.p12').readAsBytesSync(),
    'secret',
  );
  assert(chain.length == 2);
  final secret = File('${files.home}/secret.key').readAsBytesSync();
  assert('${keyIn(secret, 'secret').der}' == '${key!.der}');
  final pairs = [
    (other, other),
    for (final library in TlsLibrary.all) ...[
      if (library.abilities(isServer: true) != null) (other, library),
      (library, other),
    ],
  ];
  for (final (client, server) in pairs) {
    for (final host in ['localhost', '127.0.0.1', 'example.com']) {
      // An identity belongs to one library.
      TlsIdentity trusting() => TlsIdentity(trusted: [read('ca.pem')]);
      final keys = <String>[];
      final left = client.open(
        trusting(),
        TlsRequest(
          host: host,
          protocols: ['a', 'b'],
          keyLog: identical(client, other) ? keys.add : null,
        ),
      );
      final right = server.open(
        TlsIdentity(chain: chain, key: key),
        TlsRequest(protocols: ['b', 'a']),
      );
      try {
        await talk(left, right);
        assert(host != 'example.com');
        final chosen = _isOwn || identical(server, other) ? 'b' : null;
        assert(left.protocol == chosen && right.protocol == chosen);
        assert('${left.certificate}' == '${chain.first}');
        if (identical(client, other)) assert(keys.isNotEmpty);
      } on TlsFailure catch (failure) {
        assert(host == 'example.com');
        // The other side can hear of it first.
        assert(failure.isDistrust || await distrusts(left));
      }
      left.close();
      right.close();
    }
  }
}

Future<bool> distrusts(TlsSession session) async {
  while (true) {
    try {
      session.shakeHands();
    } on TlsFailure catch (failure) {
      return failure.isDistrust;
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

Future<void> talk(TlsSession left, TlsSession right) async {
  /// Lets a library that works on threads of its own go on.
  Future<void> turn() {
    final result = Completer<void>();
    for (final side in [left, right]) {
      side.onProgress = () {
        if (!result.isCompleted) result.complete();
      };
    }
    return result.future.timeout(
      const Duration(milliseconds: 20),
      onTimeout: () {},
    );
  }

  void move(TlsSession from, TlsSession to) {
    for (var data = from.takeOutput(); data != null; data = from.takeOutput()) {
      // One byte alone at the start.
      to
        ..receive(Uint8List.sublistView(data, 0, 1))
        ..receive(Uint8List.sublistView(data, 1));
    }
  }

  var isDone = false;
  while (!isDone) {
    final isLeftDone = left.shakeHands();
    move(left, right);
    isDone = right.shakeHands() && isLeftDone;
    move(right, left);
    if (!isDone) await turn();
  }
  Future<Uint8List?> hear(TlsSession from, TlsSession to) async {
    while (true) {
      move(from, to);
      final heard = to.read(100);
      if (heard == null || heard.isNotEmpty) return heard;
      await turn();
    }
  }

  left.write(utf8.encode('question'));
  assert(utf8.decode((await hear(left, right))!) == 'question');
  assert(right.read(100)!.isEmpty);
  right
    ..write(utf8.encode('answer'))
    ..end();
  assert(utf8.decode((await hear(right, left))!) == 'answer');
  left.receiveEnd();
  assert(await hear(right, left) == null);
}
