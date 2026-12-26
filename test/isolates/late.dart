// Messages to ports of isolates that have ended. A later isolate may have got
// the mailbox of one, with fewer ports than that had.
import 'dart:isolate';
import 'dart:typed_data';

void many(SendPort to) {
  final ports = [for (var i = 0; i < 1000; i++) ReceivePort()];
  to.send(ports.last.sendPort);
  for (final port in ports) {
    port.close();
  }
}

void one(SendPort to) {
  final own = ReceivePort();
  // What lies behind the few ports of this isolate is no address.
  final others = [
    for (var i = 0; i < 2000; i++) Float64List(8)..fillRange(0, 8, i - 1.2e200),
  ];
  own.listen((message) {
    own.close();
    to.send('$message ${others.length}');
  });
  to.send(own.sendPort);
}

Future<void> main() async {
  final old = <SendPort>[];
  for (var i = 0; i < 8; i++) {
    final from = ReceivePort(), end = ReceivePort();
    await Isolate.spawn(many, from.sendPort, onExit: end.sendPort);
    old.add(await from.first as SendPort);
    await end.first;
  }
  for (var i = 0; i < 4; i++) {
    final from = ReceivePort();
    await Isolate.spawn(one, from.sendPort);
    await for (final message in from) {
      if (message is SendPort) {
        for (final port in old) {
          port.send('late');
        }
        message.send('in time');
      } else {
        if (message != 'in time 2000') throw StateError('$message');
        from.close();
      }
    }
  }
}
