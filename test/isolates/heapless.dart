import 'dart:ffi';
import 'dart:isolate';

import 'dartc:memory';

/// Waits until [word] is no more zero, and gives what comes of the wait.
@heapless
int wait(Pointer<Int64> word) {
  var rounds = 1;
  while (word.loadAcquire() == 0) {
    rounds = rounds * 5 + 1;
  }
  return rounds & 0;
}

/// Tells at its second word that it waits for the first, and at its third that
/// it does no more.
void _waitAt(int at) {
  final words = Pointer<Int64>.fromAddress(at);
  (words + 1).storeRelease(1);
  (words + 2).storeRelease(1 + wait(words));
  while (true) {}
}

/// A function without the heap ends before a kill ends its isolate.
Future<void> main() async {
  final words = memory<Int64>(3)..clear(3);
  final isolate = await Isolate.spawn(_waitAt, words.address);
  final ended = ReceivePort();
  isolate.addOnExitListener(ended.sendPort);
  while ((words + 1).loadAcquire() == 0) {}
  isolate.kill(priority: Isolate.immediate);
  await Future<void>.delayed(const Duration(milliseconds: 50));
  print((words + 2).loadAcquire());
  words.storeRelease(1);
  await ended.first;
  print((words + 2).loadAcquire());
  memory.free(words);
}
