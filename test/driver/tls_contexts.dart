/// Runs the same TLS client against a peer that independently reports the
/// actual handshake keys and checks for a client certificate on renegotiation.
const tlsContexts = r'''
import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final dir = Platform.script.resolve('.').toFilePath();
  final client = SecurityContext()
    ..useCertificateChain('${dir}client.p12', password: 'test-pass')
    ..usePrivateKey('${dir}client.p12', password: 'test-pass')
    ..setTrustedCertificates('${dir}ca.pem');
  final rejecting = SecurityContext()
    ..useCertificateChain('${dir}client.p12', password: 'test-pass')
    ..usePrivateKey('${dir}client.p12', password: 'test-pass');
  final refused = await Process.start(args.single, [
    '771',
    '2',
  ], workingDirectory: dir);
  final address = await utf8.decoder
      .bind(refused.stdout)
      .transform(const LineSplitter())
      .first;
  var decisions = 0;
  try {
    await SecureSocket.connect(
      'localhost',
      int.parse(address),
      context: rejecting,
      onBadCertificate: (_) {
        decisions++;
        return false;
      },
    );
    throw StateError('connection should fail');
  } on HandshakeException {
    if (decisions != 1 || await refused.exitCode != 0)
      throw StateError('peer completed before trust');
  }
  for (final (version, renegotiates, enabled) in [
    (0x303, false, false),
    (0x304, false, false),
    (0x303, true, false),
    (0x303, true, true),
  ]) {
    final peer = await Process.start(args.single, [
      '$version',
      renegotiates ? '1' : '0',
    ], workingDirectory: dir);
    final logs = <String>{}, peerLogs = <String>{};
    final port = Completer<int>();
    final readLogs = peer.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach((line) {
          if (!port.isCompleted) {
            port.complete(int.parse(line));
          } else {
            peerLogs.add(line.trim().toUpperCase());
          }
        });
    final errors = peer.stderr.drain<void>();
    client.allowLegacyUnsafeRenegotiation = enabled;
    bool success = false, unavailable = false;
    SecureSocket? socket;
    try {
      socket = await SecureSocket.connect(
        'localhost',
        await port.future,
        context: client,
        keyLog: (line) => logs.add(line.trim().toUpperCase()),
      );
      socket.done.ignore();
      socket.add([1]);
      var count = 0;
      await for (final bytes in socket) {
        count += bytes.length;
        if (count == 1) {
          socket.add([2]);
          await socket.flush();
        }
      }
      success = count == 2;
    } on TlsException catch (e) {
      unavailable = e.message.contains('cannot log TLS 1.3');
    } on SocketException {
      // The peer can observe the rejected renegotiation first.
    } finally {
      socket?.destroy();
    }
    final exit = await peer.exitCode;
    await readLogs;
    await errors;
    if (unavailable) {
      print('TLS 1.3 system key logging unavailable');
      continue;
    }
    if (success && exit == 0) {
      if (version == 0x303) {
        if (peerLogs.length != 1 || !logs.contains(peerLogs.single))
          throw StateError('TLS 1.2 peer secrets differ');
      } else {
        for (final kind in [
          'CLIENT_HANDSHAKE_TRAFFIC_SECRET',
          'SERVER_HANDSHAKE_TRAFFIC_SECRET',
          'CLIENT_TRAFFIC_SECRET_0',
          'SERVER_TRAFFIC_SECRET_0',
          'EXPORTER_SECRET',
        ]) {
          final line = logs.singleWhere((s) => s.startsWith('$kind '));
          if (!peerLogs.contains(line))
            throw StateError('TLS 1.3 peer secret differs: $kind');
        }
      }
      print('$version: matching keys, renegotiation $renegotiates');
    } else {
      print('$version: refused');
    }
  }
}
''';
