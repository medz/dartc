@TestOn('mac-os')
@Tags(['native'])
@Timeout.factor(8)
library;

import 'dart:ffi';
import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';
import 'tls_contexts.dart';

/// A server and clients over TLS, with certificates of a test authority next
/// to it, and HTTPS.
const _source = r'''
import 'dart:convert';
import 'dart:io';

final dir = Platform.script.resolve('.').toFilePath();

Future<void> attempt(String name, Future<Object?> Function() work) async {
  try {
    print('$name: ${await work()}');
  } catch (e) {
    print('$name fails: ${e.runtimeType}');
  }
}

String hex(List<int> bytes) =>
    [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();

Future<void> main() async {
  final serverContext = SecurityContext()
    ..useCertificateChain('${dir}server.pem')
    ..usePrivateKey('${dir}server_key.pem');
  final server = await SecureServerSocket.bind('127.0.0.1', 0, serverContext);
  // Clients can try more than one connection, and leave the others.
  server.listen((client) async {
    final text = await utf8.decoder.bind(client).first;
    client.write('echo $text');
    await client.close();
  }, onError: (_) {});
  final trusting = SecurityContext()..setTrustedCertificates('${dir}ca.pem');
  final socket = await SecureSocket.connect(
    'localhost',
    server.port,
    context: trusting,
  );
  final cert = socket.peerCertificate!;
  print('${cert.subject} ${cert.issuer} ${cert.startValidity}');
  print('${cert.endValidity} ${hex(cert.sha1)}');
  print(cert.pem == File('${dir}server.pem').readAsStringSync());
  socket.write('hi');
  await socket.flush();
  print(await utf8.decoder.bind(socket).join());
  await socket.close();
  await attempt(
    'untrusted',
    () => SecureSocket.connect('localhost', server.port),
  );
  await attempt('wrong hostname', () async {
    final raw = await Socket.connect('127.0.0.1', server.port);
    return SecureSocket.secure(raw, host: 'other.invalid', context: trusting);
  });
  await attempt('leaf trusted', () async {
    final leaf = SecurityContext()..setTrustedCertificates('${dir}server.pem');
    final s = await SecureSocket.connect(
      'localhost',
      server.port,
      context: leaf,
    );
    s.write('x');
    final r = await utf8.decoder.bind(s).join();
    await s.close();
    return r;
  });
  await attempt('bad accepted', () async {
    final s = await SecureSocket.connect(
      'localhost',
      server.port,
      onBadCertificate: (c) => c.subject == '/CN=localhost',
    );
    s.write('x');
    final r = await utf8.decoder.bind(s).join();
    await s.close();
    return r;
  });
  await attempt(
    'bad refused',
    () => SecureSocket.connect(
      'localhost',
      server.port,
      onBadCertificate: (c) => false,
    ),
  );
  await server.close();
  final https = await HttpServer.bindSecure('127.0.0.1', 0, serverContext);
  https.listen(
    (r) => r.response
      ..write('secure ${r.uri.path}')
      ..close(),
  );
  final client = HttpClient(context: trusting);
  final request = await client.getUrl(
    Uri.parse('https://localhost:${https.port}/p'),
  );
  print(await utf8.decoder.bind(await request.close()).join());
  client.close();
  await https.close();
}
''';

/// Negotiates TLS 1.3 and the first protocol that both peers support.
const _protocols = r'''
import 'dart:convert';
import 'dart:io';

final dir = Platform.script.resolve('.').toFilePath();

Future<void> main(List<String> args) async {
  final minimum = args.isEmpty
      ? TlsProtocolVersion.tls1_3
      : TlsProtocolVersion.tls1_2;
  final context = SecurityContext()
    ..minimumTlsProtocolVersion = minimum
    ..useCertificateChain('${dir}trusted.pem')
    ..usePrivateKey('${dir}server_key.pem')
    ..setAlpnProtocols(['h2', 'http/1.1'], true);
  final server = await SecureServerSocket.bind('127.0.0.1', 0, context);
  server.listen((client) async {
    client.write('${client.selectedProtocol}');
    await client.close();
    // What is not listened to would keep the program going.
    client.destroy();
  }, onError: (_) {});
  final trusting = SecurityContext()
    ..minimumTlsProtocolVersion = minimum
    ..setTrustedCertificates('${dir}ca.pem');
  Iterable<List<String>> offers(List<String> offered, List<String> left) sync* {
    yield offered;
    for (final next in left)
      yield* offers(
        [...offered, next],
        [
          for (final item in left)
            if (item != next) item,
        ],
      );
  }

  var count = 0;
  for (final offered in offers([], ['h2', 'http/1.1', 'spdy/3'])) {
    final socket = await SecureSocket.connect(
      'localhost',
      server.port,
      context: trusting,
      supportedProtocols: offered,
    );
    final told = await utf8.decoder.bind(socket).join();
    final expected = ['h2', 'http/1.1'].where(offered.contains).firstOrNull;
    if (socket.selectedProtocol != expected || told != '$expected')
      throw StateError('offered $offered');
    count++;
    socket.destroy();
  }
  print('$count ALPN offers');
  await server.close();
}
''';

/// Asks clients for certificates, which they give.
const _clientCertificates = r'''
import 'dart:convert';
import 'dart:io';

final dir = Platform.script.resolve('.').toFilePath();

Future<void> main() async {
  final context = SecurityContext()
    ..useCertificateChain('${dir}server.pem')
    ..usePrivateKey('${dir}server_key.pem')
    ..setTrustedCertificates('${dir}ca.pem')
    ..setClientAuthorities('${dir}ca.pem')
    ..setClientAuthorities('${dir}names.pem');
  final server = await SecureServerSocket.bind(
    '127.0.0.1',
    0,
    context,
    requireClientCertificate: true,
  );
  server.listen((client) async {
    client.write('${client.peerCertificate?.subject}');
    await client.close();
    client.destroy();
  });
  final identified = SecurityContext()
    ..setTrustedCertificates('${dir}ca.pem')
    ..useCertificateChain('${dir}client.pem')
    ..usePrivateKey('${dir}client_key.pem', password: 'test-pass');
  for (final file in ['client', 'cert-only', 'key-only']) {
    final bags = '${dir}$file.p12';
    identified
      ..setTrustedCertificates(bags, password: 'test-pass')
      ..setClientAuthorities(bags, password: 'test-pass');
    try {
      identified.usePrivateKey(bags, password: 'test-pass');
      if (file == 'cert-only') throw StateError('accepted missing key');
    } on ArgumentError {
      if (file != 'cert-only') rethrow;
    }
    try {
      identified.useCertificateChain(bags, password: 'test-pass');
      if (file == 'key-only') throw StateError('accepted missing certificate');
    } on TlsException {
      if (file != 'key-only') rethrow;
    }
  }
  final socket = await SecureSocket.connect(
    'localhost',
    server.port,
    context: identified,
  );
  final told = await utf8.decoder.bind(socket).join();
  print('${socket.peerCertificate?.subject} $told');
  socket.destroy();
  final observer = await Process.start('openssl', [
    's_client',
    '-tls1_2',
    '-prexit',
    '-connect',
    '127.0.0.1:${server.port}',
    '-cert',
    '${dir}client.pem',
    '-key',
    '${dir}client_key.pem',
    '-pass',
    'pass:test-pass',
    '-CAfile',
    '${dir}ca.pem',
  ]);
  final output = utf8.decoder.bind(observer.stdout).join();
  final errors = observer.stderr.drain<void>();
  await observer.stdin.close();
  final names = (await output)
      .split('Acceptable client certificate CA names')
      .skip(1)
      .first;
  final advertised = names
      .split(RegExp(r'(?:Requested|Shared|Peer|Client Certificate Types|---)'))
      .first;
  print(
    advertised.contains('dartc test CA') &&
        advertised.contains('dartc advertised CA'),
  );
  await errors;
  await observer.exitCode;
  await server.close();
  final invalid = SecurityContext();
  for (final read in [
    invalid.setTrustedCertificates,
    invalid.setClientAuthorities,
  ]) {
    try {
      read('${dir}trusted.pem');
    } on TlsException {
      print('refused auxiliary trust');
    }
  }
  try {
    invalid.usePrivateKey('${dir}client_key.pem', password: 'wrong');
  } on ArgumentError {
    print('refused wrong password');
  }
}
''';

/// Makes a test authority, and a certificate for `localhost` that it signs,
/// and one for a client, in [directory]. They are made each time, so that they
/// never expire.
void _makeCertificates(String directory) {
  void run(List<String> arguments) {
    final result = Process.runSync(
      'openssl',
      arguments,
      workingDirectory: directory,
    );
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }

  const days = ['-days', '30'];
  run([
    'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', //
    'ca_key.pem', '-out', 'ca.pem', ...days, '-subj', '/CN=dartc test CA',
  ]);
  run([
    'ecparam', '-name', 'prime256v1', '-genkey', '-noout', '-out', 'ec.pem', //
  ]);
  run([
    'pkcs8', '-topk8', '-in', 'ec.pem', '-v2', 'aes-256-cbc', //
    '-passout', 'pass:test-pass', '-out', 'client_key.pem',
  ]);
  for (final (name, usage) in [
    ('server', 'serverAuth'),
    ('client', 'clientAuth'),
  ]) {
    File('$directory/$name.cnf').writeAsStringSync(
      'subjectAltName=DNS:localhost,IP:127.0.0.1\n'
      'basicConstraints=CA:FALSE\n'
      'extendedKeyUsage=$usage\n'
      'keyUsage=digitalSignature,keyEncipherment\n',
    );
    final key = '${name}_key.pem';
    run([
      'req',
      '-new',
      if (name == 'client') ...[
        '-key',
        key,
        '-passin',
        'pass:test-pass',
      ] else ...[
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-keyout',
        key,
      ],
      '-out',
      '$name.csr',
      '-subj',
      name == 'server' ? '/CN=localhost' : '/CN=client',
    ]);
    // Systems take certificates of servers for only so long.
    run([
      'x509', '-req', '-in', '$name.csr', '-CA', 'ca.pem', '-CAkey', //
      'ca_key.pem', '-CAcreateserial', '-out', '$name.pem', ...days, //
      '-extfile', '$name.cnf',
    ]);
  }
  run([
    'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', 'names.key', //
    '-out', 'names.pem', ...days, '-subj', '/CN=dartc advertised CA',
  ]);
  _makeCertificateFormats(run);
}

void _makeCertificateFormats(void Function(List<String>) run) {
  for (final (file, certificates) in [
    ('client.p12', ['-in', 'client.pem', '-certfile', 'ca.pem']),
    ('cert-only.p12', ['-nokeys', '-in', 'client.pem']),
    ('key-only.p12', ['-nocerts']),
  ]) {
    run([
      'pkcs12', '-export', '-inkey', 'client_key.pem', '-passin', //
      'pass:test-pass', ...certificates, '-certpbe', 'AES-256-CBC', //
      '-keypbe', 'AES-256-CBC', '-passout', 'pass:test-pass', '-out', file,
    ]);
  }
  run([
    'x509',
    '-in',
    'server.pem',
    '-addtrust',
    'serverAuth',
    '-trustout',
    '-out',
    'trusted.pem',
  ]);
}

void main() {
  test('secure sockets do what they do officially', () => _agrees(_source));

  test('protocols are chosen as officially', () {
    return _agrees(_protocols, needsTls13: true);
  });

  test('clients give certificates as officially', () {
    return _agrees(_clientCertificates);
  });

  test('negotiated secrets and client renegotiation', () async {
    final directory = writeSources({'main.dart': tlsContexts});
    _makeCertificates(directory.path);
    final program = '${directory.path}/program',
        path = '${directory.path}/main.dart';
    final peer = '${directory.path}/peer';
    File('test/driver/tls_peer.c').copySync('$peer.c');
    File('test/driver/tls_peer_exporter.h')
        .copySync('${directory.path}/tls_peer_exporter.h');
    for (final host in Host.all) {
      final built = host.compileC([
        '$peer.c',
        '-o',
        peer,
        '-ldl',
      ], directory.path);
      expect(built.exitCode, 0, reason: '${built.stderr}');
      for (final provider in TlsProvider.values) {
        writeProgram(
          await compileProgram(
            path,
            CompileOptions(target: host.target, tlsProvider: provider),
          ),
          program,
        );
        final run = await host.run(program, arguments: [peer]);
        expect(
          run.code,
          0,
          reason: '${host.target} $provider\n${run.output}${run.errors}',
        );
        expect(
          run.output,
          [
            '771: matching keys, renegotiation false',
            host.isLinux || (provider == .boringSsl && _macHasTls13)
                ? '772: matching keys, renegotiation false'
                : _macHasTls13
                ? 'TLS 1.3 system key logging unavailable'
                : 'TLS 1.3 unavailable',
            '771: refused',
            '771: matching keys, renegotiation true',
            '',
          ].join('\n'),
          reason: run.errors,
        );
      }
    }
  });
}

bool get _macHasTls13 {
  try {
    DynamicLibrary.open('libssl.48.dylib').close();
    return true;
  } on ArgumentError {
    return false;
  }
}

/// Checks that [source] does on the native targets what it does officially.
Future<void> _agrees(String source, {bool needsTls13 = false}) async {
  final directory = writeSources({'main.dart': source});
  final path = '${directory.path}/main.dart';
  _makeCertificates(directory.path);
  final expected = Process.runSync('$hostSdk/bin/dart', ['run', path]);
  expect(expected.exitCode, 0, reason: '${expected.stderr}');
  final program = '${directory.path}/program';
  for (final host in Host.all) {
    for (final provider in TlsProvider.values) {
      writeProgram(
        await compileProgram(
          path,
          CompileOptions(target: host.target, tlsProvider: provider),
        ),
        program,
      );
      final run = await host.run(
        program,
        arguments: [
          if (needsTls13 &&
              provider == .system &&
              !host.isLinux &&
              !_macHasTls13)
            'tls1.2',
        ],
      );
      expect(run.output, expected.stdout, reason: '${host.target}');
      expect(run.code, 0, reason: '${host.target}\n${run.errors}');
    }
  }
}
