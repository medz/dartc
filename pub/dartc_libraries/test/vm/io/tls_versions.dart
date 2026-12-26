import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartc_libraries/digests.dart';
import 'package:dartc_libraries/tls/tls.dart';

/// Whether clients use `package:tls`, as on Android.
const _isOwn = bool.fromEnvironment('dartc.tls.own');

/// Which library, version and protocol a connection gets, against the program
/// `openssl`, which tells what it saw.
Future<void> main(List<String> arguments) async {
  if (arguments case [final port]) return trustsSystem(int.parse(port));
  // Unless all is done.
  exitCode = 1;
  digests();
  choice();
  final home = Directory.systemTemp.createTempSync();
  try {
    certify(home.path, 'cert', 'extendedKeyUsage=serverAuth');
    for (final (i, step) in [
      current,
      old,
      keyLogs,
      between,
      systemRoots,
      release,
      distrust,
    ].indexed) {
      stderr.writeln('Step $i');
      // One that waits for ever would leave no word of where.
      await step(home.path).timeout(const Duration(minutes: 1));
    }
  } on Object catch (error, stack) {
    // A server that still runs keeps the directory of Windows.
    stderr.writeln('$error\n$stack');
    exit(1);
  }
  home.deleteSync(recursive: true);
  exitCode = 0;
}

/// Makes a certificate for this system, by itself or an authority.
void certify(String home, String name, String more, {String? by}) {
  void run(String arguments) {
    final result = Process.runSync(
      'openssl',
      arguments.split(' '),
      workingDirectory: home,
    );
    assert(result.exitCode == 0, '$arguments: ${result.stderr}');
  }

  final key = '-newkey rsa:2048 -nodes -keyout $name.key';
  if (by == null) {
    return run(
      'req -x509 $key -out $name.pem -days 9 -subj /CN=localhost '
      '-addext subjectAltName=DNS:localhost -addext $more',
    );
  }
  File('$home/$name.ext').writeAsStringSync(
    'basicConstraints=CA:${more.contains('keyCertSign')}\n'
    'subjectAltName=DNS:localhost\n$more\n',
  );
  run('req -new $key -out $name.csr -subj /CN=$name');
  run(
    'x509 -req -in $name.csr -CA $by.pem -CAkey $by.key -CAcreateserial '
    '-days 9 -extfile $name.ext -out $name.pem',
  );
}

void digests() {
  String hex(List<int> bytes) =>
      [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')].join();
  // The examples of the two documents.
  assert(hex(md5(const [])) == 'd41d8cd98f00b204e9800998ecf8427e');
  assert(hex(md5(utf8.encode('abc'))) == '900150983cd24fb0d6963f7d28e17f72');
  assert(
    hex(sha1(utf8.encode('abc'))) == 'a9993e364706816aba3e25717850c26c9cd0d89d',
  );
  assert(
    hex(
          sha1(
            utf8.encode(
              'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq',
            ),
          ),
        ) ==
        '84983e441c3bd26ebaae4aa1f95129e5e54670f1',
  );
}

/// The choice follows from what the libraries can do alone.
void choice() {
  const both = {TlsVersion.tls12, TlsVersion.tls13};
  const full = TlsAbilities('full', newest: .tls13, logged: both);
  const silent = TlsAbilities('silent', newest: .tls13);
  const half = TlsAbilities('half', newest: .tls13, logged: {.tls12});
  const old = TlsAbilities('old', newest: .tls12, logged: {.tls12});
  void log(String line) {}
  final any = TlsIdentity(), strict = TlsIdentity(needsTls13: true);
  final plain = TlsRequest(host: 'a');
  final logs = TlsRequest(host: 'a', keyLog: log);
  for (final (all, identity, request, expected) in [
    // The newest version wins, else the first library.
    ([old, silent, full], any, plain, 'silent'),
    ([old], any, plain, 'old'),
    // What is missing is told, never left out.
    ([old], strict, plain, 'old has no TLS 1.3'),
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
  final chosen = TlsLibrary.choose(any, plain);
  assert(
    chosen.abilities(isServer: false)!.library ==
        (_isOwn
            ? 'dartc'
            : Platform.isMacOS
            ? 'Network.framework'
            : Platform.isWindows
            ? 'Schannel'
            : 'OpenSSL'),
  );
  assert(identical(TlsLibrary.choose(strict, plain), chosen));
}

/// `openssl` as a server that answers each request with what it knows about the
/// connection and all before.
final class Peer(
  final Process _process,
  final Future<void> _ended,
  final int port,
) {
  static Future<Peer> start(String home, List<String> flags) async {
    final free = await ServerSocket.bind('127.0.0.1', 0);
    final port = free.port;
    await free.close();
    // The input ends with this program, however that ends.
    final process = await Process.start(Platform.isWindows ? 'openssl' : 'sh', [
      if (Platform.isWindows)
        's_server'
      else ...[
        '-c',
        r'openssl s_server "$@" & cat; kill $!',
        'sh',
      ],
      ...['-accept', '$port', '-www', '-alpn', 'http/1.1'],
      ...['-cert', 'cert.pem', '-key', 'cert.key', ...flags],
    ], workingDirectory: home);
    final started = Completer<void>();
    final ended = process.stdout.transform(utf8.decoder).listen((text) {
      if (text.contains('ACCEPT') && !started.isCompleted) started.complete();
    }).asFuture<void>();
    await started.future;
    stderr.writeln('$port listens');
    return Peer(process, ended, port);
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

  Future<void> stop() async {
    stderr.writeln('$port stops');
    if (Platform.isWindows) {
      // The command can be one that starts the real one.
      final all = ['/F', '/T', '/PID', '${_process.pid}'];
      final result = await Process.run('taskkill', all);
      assert(result.exitCode == 0, '${result.stderr}');
    } else {
      unawaited(_process.stdin.close());
    }
    await (_process.exitCode, _ended).wait;
  }
}

/// The version that the server saw, and how many connections it got so far.
Future<(String, int)> ask(SecureSocket socket) async {
  assert(socket.selectedProtocol == 'http/1.1');
  socket.write('GET / HTTP/1.0\r\n\r\n');
  final page = await utf8.decodeStream(socket);
  stderr.writeln('${socket.remotePort} answered');
  // In TLS 1.2 the server ended both sides, which only the socket may tell.
  await failure(() async {
    socket.write('more');
    await socket.flush();
  }());
  await failure(socket.close());
  assert(page.contains('server accepts'), page);
  return (
    RegExp(r'(?:New|Reused), (\S+), Cipher').firstMatch(page)![1]!,
    int.parse(RegExp(r'(\d+) server accepts').firstMatch(page)![1]!),
  );
}

SecurityContext trusting(String home) =>
    SecurityContext()..setTrustedCertificates('$home/cert.pem');

Future<Object?> failure(Future<Object?> work) =>
    work.then<Object?>((_) => null, onError: (Object error) => error);

/// RFC 8446, 4.2.1: the server chooses the version from those that the client
/// supports.
Future<void> current(String home) async {
  final context = trusting(home);
  final peer = await Peer.start(home, const []);
  final (version, count) = await ask(await peer.connect(context));
  assert(version == 'TLSv1.3' && count == 1);
  final strict = trusting(home)..minimumTlsProtocolVersion = .tls1_3;
  assert(await ask(await peer.connect(strict)) == ('TLSv1.3', 2));
  // Nobody took the untrusted server for one that was trusted before.
  assert(
    await failure(peer.connect(SecurityContext())) is CertificateException,
  );
  assert(await ask(await peer.connect(context)) == ('TLSv1.3', 4));
  await peer.stop();
}

/// No other version and no other library follows where the server is older than
/// what the client asks for.
Future<void> old(String home) async {
  final context = trusting(home);
  // What a newer server of the same name left behind is no use to these.
  final newer = await Peer.start(home, const []);
  assert(await ask(await newer.connect(context)) == ('TLSv1.3', 1));
  await newer.stop();
  final peer = await Peer.start(home, const ['-tls1_2']);
  final other = await Peer.start(home, const ['-tls1_2']);
  final open = await other.connect(context);
  context.minimumTlsProtocolVersion = .tls1_3;
  assert(await failure(peer.connect(context)) is HandshakeException);
  assert(await ask(open) == ('TLSv1.2', 1));
  context.minimumTlsProtocolVersion = .tls1_2;
  assert(await ask(await peer.connect(context)) == ('TLSv1.2', 2));
  await peer.stop();
  await other.stop();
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
    final tells = _isOwn || Platform.isLinux;
    if (!tells) {
      final error = await failure(connecting);
      assert(error is TlsException && error.message.contains('keys'));
    } else {
      await ask(await connecting);
      assert(lines.any((line) => line.startsWith(label)));
    }
    final (_, count) = await ask(await peer.connect(trusting(home)));
    assert(count == (tells ? 2 : 1));
    await peer.stop();
  }
}

/// A server sends every certificate that a client needs besides the root. The
/// client is one that finds no others in the system.
Future<void> between(String home) async {
  certify(home, 'middle', 'keyUsage=keyCertSign', by: 'cert');
  certify(home, 'last', 'extendedKeyUsage=serverAuth', by: 'middle');
  final middle = File('$home/middle.pem').readAsStringSync();
  File('$home/last.pem').writeAsStringSync(middle, mode: .append);
  final server = await SecureServerSocket.bind(
    '127.0.0.1',
    0,
    SecurityContext()
      ..useCertificateChain('$home/last.pem')
      ..usePrivateKey('$home/last.key'),
  );
  server.listen((socket) => socket.close());
  final client = await Process.run('openssl', [
    ...['s_client', '-connect', '127.0.0.1:${server.port}', '-brief'],
    ...['-CAfile', '$home/cert.pem', '-verify_return_error'],
  ]);
  final told = '${client.stderr}';
  assert(told.contains('Verification: OK'), told);
  await server.close();
}

/// The roots of the system count unless the program names its own. Those of
/// the others belong to an administrator, so only Linux can have one more here.
Future<void> systemRoots(String home) async {
  if (!Platform.isLinux) return;
  final peer = await Peer.start(home, const []);
  final result = await Process.run(
    Platform.resolvedExecutable,
    ['${peer.port}'],
    environment: {'SSL_CERT_FILE': '$home/cert.pem'},
  );
  assert(result.exitCode == 0, '${result.stderr}');
  await peer.stop();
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
  int open() => Platform.isWindows
      ? 0 // It has no such directory.
      : Directory('/dev/fd').listSync(followLinks: false).length;
  Future<void> all() async {
    await ask(await peer.connect(trusting(home)));
    final gone = (await peer.connect(trusting(home)))..destroy();
    assert(gone.selectedProtocol == 'http/1.1');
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
  await peer.stop();
}

/// The program decides about a server that is not trusted before that server
/// gets the certificate of this side.
Future<void> distrust(String home) async {
  final made = Process.runSync(
    'openssl',
    ('req -x509 -newkey rsa:2048 -nodes -keyout client.key -out client.pem '
            '-days 9 -subj /CN=client')
        .split(' '),
    workingDirectory: home,
  );
  assert(made.exitCode == 0, '${made.stderr}');
  final client = SecurityContext()
    ..useCertificateChain('$home/client.pem')
    ..usePrivateKey('$home/client.key');
  // With TLS 1.2, Schannel sends the certificate before anyone can judge.
  for (final version in [
    if (_isOwn || !Platform.isWindows) '-tls1_2',
    '-tls1_3',
  ]) {
    for (final accepts in [false, true]) {
      final free = await ServerSocket.bind('127.0.0.1', 0);
      final port = free.port;
      await free.close();
      // It asks for a certificate and tells which one it got.
      final server = await Process.start('openssl', [
        's_server',
        ...['-accept', '$port', '-cert', 'cert.pem', '-key', 'cert.key'],
        // It serves pages, so it reads nothing here.
        ...[version, '-verify', '1', '-naccept', '1', '-www'],
      ], workingDirectory: home);
      final listens = Completer<void>();
      final told = StringBuffer();
      final ended = Future.wait([
        for (final output in [server.stdout, server.stderr])
          output.transform(utf8.decoder).forEach((text) {
            told.write(text);
            if (!listens.isCompleted && '$told'.contains('ACCEPT')) {
              listens.complete();
            }
          }),
      ]);

      /// One that hangs tells where and what the server said.
      Future<T> at<T>(String place, Future<T> work) => work.timeout(
        const Duration(seconds: 15),
        onTimeout: () {
          server.kill();
          throw StateError('$version $accepts, $place: $told');
        },
      );
      await at('listening', listens.future);
      try {
        (await at(
          'connecting',
          SecureSocket.connect(
            'localhost',
            port,
            context: client,
            onBadCertificate: (_) => accepts,
          ),
        )).destroy();
        assert(accepts);
      } on CertificateException {
        assert(!accepts);
      }
      await at('ending', (server.exitCode, ended).wait);
      // Versions of the program write the name with or without spaces.
      assert('$told'.contains(RegExp('CN ?= ?client')) == accepts, '$told');
    }
  }
}
