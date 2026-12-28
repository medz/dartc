/// A program that is built with `-Dtls.compact=true`. It says a line to the
/// server of OpenSSL at a port of this machine and prints what comes back, or
/// why there is no connection.
library;

import 'dart:convert';
import 'dart:io';

import 'package:tls/io.dart';

import 'openssl.dart';

Future<void> main(List<String> arguments) async {
  final [port, roots] = arguments;
  try {
    final client = await TlsSocket.secure(
      await Socket.connect('127.0.0.1', int.parse(port)),
      host: hostName,
      roots: TlsRoots.pem(await File(roots).readAsString()),
    );
    client.writeln('abc');
    final lines = client.cast<List<int>>().transform(utf8.decoder);
    stdout.writeln(await lines.transform(const LineSplitter()).first);
    client.destroy();
  } on HandshakeException catch (failure) {
    stdout.writeln(failure.message);
  }
}
