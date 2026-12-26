import 'dart:async';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

/// Isolates that answer each other after pauses of about as long as a thread
/// looks for the next message before it sleeps, and others that end or are
/// killed meanwhile.
Future<void> main() async {
  await Future.wait([_talk(1), _talk(2), _end(3), _end(4)]);
  print('Done');
}

void _spin(int microseconds) {
  final watch = Stopwatch()..start();
  while (watch.elapsedMicroseconds < microseconds) {}
}

Future<void> _talk(int seed) async {
  final random = Random(seed), port = ReceivePort();
  final answers = StreamIterator(port);
  await Isolate.spawn(_answer, (port.sendPort, seed));
  await answers.moveNext();
  final other = answers.current as SendPort;
  for (var i = 0; i < 10000; i++) {
    _spin(random.nextInt(45));
    if (random.nextInt(200) == 0) {
      await Future<void>.delayed(Duration(microseconds: random.nextInt(300)));
    }
    final isLarge = random.nextInt(300) == 0;
    final length = 1 << 19 | random.nextInt(1 << 21);
    other.send(isLarge ? Uint8List(length) : i);
    await answers.moveNext();
    final isRight = switch (answers.current) {
      final Uint8List bytes => isLarge && bytes.length == length,
      final answer => !isLarge && answer == i,
    };
    if (!isRight) throw StateError('wrong answer to $i');
  }
  other.send(null);
  port.close();
}

void _answer((SendPort, int) start) {
  final (other, seed) = start;
  final random = Random(seed), port = ReceivePort();
  other.send(port.sendPort);
  port.listen((message) {
    if (message == null) return port.close();
    _spin(random.nextInt(45));
    other.send(message);
  });
}

Future<void> _end(int seed) async {
  final random = Random(seed);
  for (var i = 0; i < 300; i++) {
    final port = ReceivePort(), ends = ReceivePort();
    final texts = List.generate(
      random.nextInt(3) == 0 ? 60000 : 10,
      (i) => '$i',
    );
    final isolate = await Isolate.spawn(_leave, (
      port.sendPort,
      random.nextInt(60),
      texts,
    ), onExit: ends.sendPort);
    if (random.nextInt(3) == 0) {
      _spin(random.nextInt(80));
      isolate.kill(priority: Isolate.immediate);
    } else {
      final got = await port.first as List<String>;
      if (got.last != texts.last) throw StateError('wrong texts');
    }
    await ends.first;
    port.close();
    ends.close();
  }
}

void _leave((SendPort, int, List<String>) start) {
  final (other, microseconds, texts) = start;
  _spin(microseconds);
  if (microseconds.isEven) Isolate.exit(other, texts);
  other.send(texts);
}
