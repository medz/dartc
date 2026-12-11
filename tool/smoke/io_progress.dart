import 'dart:async';
import 'dart:io';
import 'dart:isolate';

Future<void> main() async {
  const connections = 24;
  final server = await RawServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final sockets = <RawSocket>[];
  final accepted = Completer<void>();
  var count = 0;
  server.listen((socket) {
    sockets.add(socket);
    socket.listen((_) {});
    if (++count == connections) accepted.complete();
  });
  var completed = 0;
  final message = Completer<int>(), timer = Completer<int>();
  final port = RawReceivePort((_) => message.complete(completed));
  try {
    // Keep descriptors waiting for data while fresh I/O work arrives.
    for (var i = 0; i < connections; i++) {
      final socket = await RawSocket.connect(server.address, server.port);
      sockets.add(socket);
      socket.listen((_) {});
    }
    await accepted.future;
    await Future<void>.delayed(Duration.zero);

    const checks = 12;
    final file = File(Platform.resolvedExecutable);
    for (var i = 0; i < checks; i++) {
      if (!await file.exists()) throw StateError('Missing executable');
      if (++completed == 1) {
        port.sendPort.send(null);
        Timer.run(() => timer.complete(completed));
      }
    }
    final messageAt = await message.future, timerAt = await timer.future;
    if (messageAt >= checks || timerAt >= checks) {
      throw StateError(
        'The message ran at $messageAt and the timer at $timerAt, '
        'with $checks consecutive I/O operations.',
      );
    }
    print('ready events ran during I/O');
  } finally {
    port.close();
    await server.close();
    for (final socket in sockets) {
      await socket.close();
    }
  }
}
