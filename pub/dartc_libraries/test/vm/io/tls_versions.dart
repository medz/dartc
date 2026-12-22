import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartc_libraries/tls/tls.dart';

/// Which library, version and protocol a connection gets, against the program
/// `openssl`, which tells what it saw.
Future<void> main(List<String> arguments) async {
  if (arguments case [final port]) return trustsSystem(int.parse(port));
  // Unless all is done.
  exitCode = 1;
  choice();
  final home = Directory.systemTemp.createTempSync();
  try {
    final result = Process.runSync(
      'openssl',
      'req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 9 '
              '-subj /CN=localhost -addext subjectAltName=DNS:localhost '
              '-addext extendedKeyUsage=serverAuth'
          .split(' '),
      workingDirectory: home.path,
    );
    assert(result.exitCode == 0, '${result.stderr}');
    await versions(home.path);
    await keyLogs(home.path);
    await systemRoots(home.path);
    await release(home.path);
  } finally {
    home.deleteSync(recursive: true);
  }
  exitCode = 0;
}

/// The choice follows from what the libraries can do alone.
void choice() {
  const both = {TlsVersion.tls12, TlsVersion.tls13};
  const full = TlsAbilities(
    'full',
    newest: .tls13,
    choosesProtocol: true,
    logged: both,
  );
  const silent = TlsAbilities('silent', newest: .tls13, choosesProtocol: true);
  const half = TlsAbilities('half', newest: .tls13, logged: {.tls12});
  const old = TlsAbilities(
    'old',
    newest: .tls12,
    choosesProtocol: true,
    logged: {.tls12},
  );
  void log(String line) {}
  final any = TlsIdentity(), strict = TlsIdentity(needsTls13: true);
  const plain = TlsRequest(host: 'a');
  const chooses = TlsRequest(host: 'a', protocols: ['h2']);
  final logs = TlsRequest(host: 'a', keyLog: log);
  for (final (all, identity, request, expected) in [
    // The newest version wins, else the first library.
    ([old, silent, full], any, plain, 'silent'),
    ([old], any, plain, 'old'),
    ([old, half], any, chooses, 'old'),
    // What is missing is told, never left out.
    ([old], strict, plain, 'old has no TLS 1.3'),
    ([half], any, chooses, 'half has no choice of a protocol for clients'),
    (<TlsAbilities>[], any, plain, 'The system has no TLS'),
    // The log never leads to an older version.
    ([full, old], any, logs, 'full'),
    ([silent, old], any, logs, 'silent does not tell the keys of TLS 1.2'),
    ([half, old], any, logs, 'half does not tell the keys of TLS 1.3'),
    ([half], strict, logs, 'half does not tell the keys of TLS 1.3'),
    ([old], any, logs, 'old'),
  ]) {
    String result;
    try {
      result = TlsAbilities.best(all, identity, request).library;
    } on TlsFailure catch (failure) {
      result = failure.message;
    }
    assert(result == expected, '$result, not $expected');
  }
  assert(OpenSsl.load(ssl: '/nowhere/ssl', crypto: '/nowhere/crypto') == null);
  final chosen = TlsLibrary.choose(any, chooses);
  assert(
    chosen.abilities(isServer: false)!.library ==
        (Platform.isMacOS ? 'Network.framework' : 'OpenSSL'),
  );
  assert(identical(TlsLibrary.choose(strict, chooses), chosen));
}

/// `openssl` as a server that answers each request with what it knows about the
/// connection and all before.
final class Peer(final Process _process, final int port) {
  static Future<Peer> start(String home, List<String> flags) async {
    final free = await ServerSocket.bind('127.0.0.1', 0);
    final port = free.port;
    await free.close();
    final process = await Process.start('openssl', [
      ...['s_server', '-accept', '$port', '-www', '-alpn', 'http/1.1'],
      ...['-cert', 'cert.pem', '-key', 'key.pem', ...flags],
    ], workingDirectory: home);
    final started = Completer<void>();
    process.stdout.transform(utf8.decoder).listen((text) {
      if (text.contains('ACCEPT') && !started.isCompleted) started.complete();
    });
    await started.future;
    return Peer(process, port);
  }

  Future<SecureSocket> connect(
    SecurityContext? context, {
    void Function(String line)? keyLog,
  }) => SecureSocket.connect(
    'localhost',
    port,
    context: context,
    keyLog: keyLog,
    supportedProtocols: ['h2', 'http/1.1'],
  );

  void stop() => _process.kill();
}

/// The version that the server saw, and how many connections it got so far.
Future<(String, int)> ask(SecureSocket socket) async {
  assert(socket.selectedProtocol == 'http/1.1');
  socket.write('GET / HTTP/1.0\r\n\r\n');
  final page = await utf8.decodeStream(socket);
  await socket.close();
  return (
    RegExp(r'New, (\S+), Cipher').firstMatch(page)![1]!,
    int.parse(RegExp(r'(\d+) server accepts').firstMatch(page)![1]!),
  );
}

SecurityContext trusting(String home) =>
    SecurityContext()..setTrustedCertificates('$home/cert.pem');

Future<Object?> failure(Future<Object?> work) =>
    work.then<Object?>((_) => null, onError: (Object error) => error);

/// RFC 8446, 4.2.1: the server chooses the version from those that the client
/// supports.
Future<void> versions(String home) async {
  final context = trusting(home);
  final current = await Peer.start(home, const []);
  final (version, count) = await ask(await current.connect(context));
  assert(version == 'TLSv1.3' && count == 1);
  final strict = trusting(home)..minimumTlsProtocolVersion = .tls1_3;
  assert(await ask(await current.connect(strict)) == ('TLSv1.3', 2));
  // Nobody took the untrusted server for one that was trusted before.
  assert(
    await failure(current.connect(SecurityContext())) is CertificateException,
  );
  assert(await ask(await current.connect(context)) == ('TLSv1.3', 4));
  current.stop();

  final old = await Peer.start(home, const ['-tls1_2']);
  final other = await Peer.start(home, const ['-tls1_2']);
  final open = await other.connect(context);
  context.minimumTlsProtocolVersion = .tls1_3;
  // No other version and no other library follows.
  assert(await failure(old.connect(context)) is HandshakeException);
  assert(await ask(open) == ('TLSv1.2', 1));
  context.minimumTlsProtocolVersion = .tls1_2;
  assert(await ask(await old.connect(context)) == ('TLSv1.2', 2));
  old.stop();
  other.stop();
}

/// The log is complete, or the connection does not begin.
Future<void> keyLogs(String home) async {
  for (final (flags, label) in [
    (const <String>[], 'CLIENT_TRAFFIC_SECRET_0 '),
    (const ['-tls1_2'], 'CLIENT_RANDOM '),
  ]) {
    final peer = await Peer.start(home, flags);
    final lines = <String>[];
    final connecting = peer.connect(trusting(home), keyLog: lines.add);
    if (Platform.isMacOS) {
      final error = await failure(connecting);
      assert(error is TlsException && error.message.contains('keys'));
    } else {
      await ask(await connecting);
      assert(lines.any((line) => line.startsWith(label)));
    }
    final (_, count) = await ask(await peer.connect(trusting(home)));
    assert(count == (Platform.isMacOS ? 1 : 2));
    peer.stop();
  }
}

/// The roots of the system count unless the program names its own. Those of
/// macOS belong to an administrator, so only Linux can have one more here.
Future<void> systemRoots(String home) async {
  if (Platform.isMacOS) return;
  final peer = await Peer.start(home, const []);
  final result = await Process.run(
    Platform.resolvedExecutable,
    ['${peer.port}'],
    environment: {'SSL_CERT_FILE': '$home/cert.pem'},
  );
  assert(result.exitCode == 0, '${result.stderr}');
  peer.stop();
}

Future<void> trustsSystem(int port) async {
  for (final context in [null, SecurityContext(withTrustedRoots: true)]) {
    final socket = await SecureSocket.connect(
      'localhost',
      port,
      context: context,
    );
    socket.destroy();
  }
}

/// Neither an end nor a failure keeps a descriptor. The program would not end
/// if a library still worked for a connection.
Future<void> release(String home) async {
  final peer = await Peer.start(home, const []);
  int open() => Directory('/dev/fd').listSync(followLinks: false).length;
  Future<void> all() async {
    await ask(await peer.connect(trusting(home)));
    (await peer.connect(trusting(home))).destroy();
    assert(await failure(peer.connect(null)) is CertificateException);
  }

  await all();
  final before = open();
  for (var i = 0; i < 20; i++) {
    await all();
  }
  while (open() > before) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  peer.stop();
}
