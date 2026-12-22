import 'dart:convert';
import 'dart:io';

import 'loops.dart' show fold;

/// A session asks and answers in turns. What each answer needs can be computed
/// elsewhere, but the session, its callbacks and its end stay in order.
Future<void> main(List<String> args) async {
  final [chain, key, count] = args;
  final server = await SecureServerSocket.bind(
    '127.0.0.1',
    0,
    SecurityContext()
      ..useCertificateChain(chain)
      ..usePrivateKey(key),
  );
  final order = <String>[];
  server.listen((socket) {
    order.add('accepted');
    socket.listen(
      (data) {
        final n = int.parse(utf8.decode(data));
        order.add('$n');
        socket.write('${fold(n, 37) + fold(n + 1, 53)}');
      },
      onDone: () {
        order.add('end');
        socket.close();
      },
    );
  });
  final socket = await SecureSocket.connect(
    'localhost',
    server.port,
    context: SecurityContext(),
    onBadCertificate: (certificate) {
      order.add('judged');
      return true;
    },
  );
  socket.write(count);
  final answers = <String>[];
  await for (final data in socket) {
    answers.add(utf8.decode(data));
    if (answers.length == 2) {
      await socket.close();
    } else {
      socket.write('3');
    }
  }
  await server.close();
  print('${order.join(' ')} $answers');
}
