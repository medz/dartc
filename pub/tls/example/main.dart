import 'dart:io';

import 'package:tls/io.dart';

/// Prints what the server of a host answers to a request for its first page.
Future<void> main(List<String> arguments) async {
  final host = arguments.firstOrNull ?? 'example.com';
  final socket = await TlsSocket.connect(host, 443, protocols: ['http/1.1']);
  socket.write('GET / HTTP/1.1\r\nHost: $host\r\nConnection: close\r\n\r\n');
  await stdout.addStream(socket);
  await socket.close();
}
