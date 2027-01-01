import 'dart:io';
import 'dart:isolate';

import 'dartc:memory';
import 'dartc:thread';

/// Waits until the word at [at] is no more zero.
void _spin(int at) {
  while (Address(at).loadAcquireInt64() == 0) {}
}

/// Does the same with calls that lead back to it, far more than can end.
void _branch(int at) => _wait(Address(at), 60);

void _wait(Address word, int depth) {
  if (depth == 0 || word.loadAcquireInt64() != 0) return;
  _wait(word, depth - 1);
  _wait(word, depth - 1);
}

Future<void> _ends(void Function(int) body, int at) async {
  final ready = ReceivePort(), ended = ReceivePort();
  final isolate = await Isolate.spawn(_enter, (body, at, ready.sendPort));
  isolate.addOnExitListener(ended.sendPort);
  await ready.first;
  isolate.kill(priority: Isolate.immediate);
  await ended.first.timeout(
    const Duration(seconds: 20),
    onTimeout: () {
      print('goes on');
      exit(1);
    },
  );
  print('ended');
}

void _enter((void Function(int), int, SendPort) start) {
  final (body, at, ready) = start;
  ready.send(null);
  body(at);
}

/// A function that isolates and threads run ends with the isolate that is to
/// end, and goes on in the thread.
Future<void> main() async {
  final word = Address.allocate(8)..fill(8);
  final threads = [
    Thread.start(_spin, word.value),
    Thread.start(_branch, word.value),
  ];
  await _ends(_spin, word.value);
  await _ends(_branch, word.value);
  word.storeReleaseInt64(1);
  for (final thread in threads) {
    thread.join();
  }
  word.free();
}
