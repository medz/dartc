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
    final lines = StreamIterator(
      peer.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    final errors = utf8.decoder.bind(peer.stderr).join();
    if (!await lines.moveNext())
      throw StateError(
        'TLS peer exited before its port: ${await peer.exitCode}',
      );
    if (lines.current == 'TLS 1.3 unavailable') {
      if (version != 0x304 || await peer.exitCode != 0)
        throw StateError('unexpected TLS peer capability');
      print(lines.current);
      await lines.cancel();
      await errors;
      continue;
    }
    final port = int.parse(lines.current);
    final readLogs = () async {
      while (await lines.moveNext()) {
        peerLogs.add(lines.current.trim().toUpperCase());
      }
    }();
    client.allowLegacyUnsafeRenegotiation = enabled;
    bool success = false, unavailable = false;
    SecureSocket? socket;
    try {
      socket = await SecureSocket.connect(
        'localhost',
        port,
        context: client,
        keyLog: (line) {
          logs.add(line.trim().toUpperCase());
          if (Platform.isMacOS && line.startsWith('EXPORTER_SECRET ')) {
            peer.stdin.write(line);
          }
        },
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
    final peerErrors = await errors;
    if (unavailable) {
      print('TLS 1.3 system key logging unavailable');
      continue;
    }
    if (peerLogs.remove('RENEGOTIATING') != renegotiates)
      throw StateError('peer failed before requesting renegotiation');
    if (success && exit == 0) {
      if (version == 0x303) {
        if (peerLogs.length != 1 || !logs.contains(peerLogs.single))
          throw StateError('TLS 1.2 peer secrets differ');
      } else {
        final verified = peerLogs.where((s) => s.startsWith('VERIFIED ')).singleOrNull;
        for (final kind in [
          'CLIENT_HANDSHAKE_TRAFFIC_SECRET',
          'SERVER_HANDSHAKE_TRAFFIC_SECRET',
          'CLIENT_TRAFFIC_SECRET_0',
          'SERVER_TRAFFIC_SECRET_0',
          'EXPORTER_SECRET',
        ]) {
          final line = logs.singleWhere((s) => s.startsWith('$kind '));
          final fields = line.split(' ');
          if (verified != null
              ? fields.length != 3 ||
                  fields[1] != verified.split(' ').last ||
                  !RegExp(r'^(?:[0-9A-F]{64}|[0-9A-F]{96})$').hasMatch(fields[2])
              : !peerLogs.contains(line))
            throw StateError('TLS 1.3 peer secret differs: $kind');
        }
      }
      print('$version: matching keys, renegotiation $renegotiates');
    } else {
      if (!renegotiates || enabled) {
        throw StateError('$version renegotiation $renegotiates: peer $exit $peerErrors');
      }
      print('$version: refused');
    }
  }
}
''';
