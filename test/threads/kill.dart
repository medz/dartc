import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'dartc:memory';
import 'dartc:thread';

/// Waits until the word at [at] is no more zero.
void _spin(int at) {
  while (Pointer<Int64>.fromAddress(at).loadAcquire() == 0) {}
}

/// Does the same with calls that lead back to it, far more than can end.
void _branch(int at) => _wait(Pointer<Int64>.fromAddress(at), 60);

void _wait(Pointer<Int64> word, int depth) {
  if (depth == 0 || word.loadAcquire() != 0) return;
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
  final word = memory<Int64>()..clear();
  final threads = [
    Thread.start(_spin, word.address),
    Thread.start(_branch, word.address),
  ];
  await _ends(_spin, word.address);
  await _ends(_branch, word.address);
  word.storeRelease(1);
  for (final thread in threads) {
    thread.join();
  }
  memory.free(word);
}
