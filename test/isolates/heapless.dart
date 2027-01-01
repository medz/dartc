import 'dart:isolate';

import 'dartc:memory';

/// Waits until [word] is no more zero, and gives what comes of the wait.
@heapless
int wait(Address word) {
  var rounds = 1;
  while (word.loadAcquireInt64() == 0) {
    rounds = rounds * 5 + 1;
  }
  return rounds & 0;
}

/// Tells at its second word that it waits for the first, and at its third that
/// it does no more.
void _waitAt(int at) {
  final words = Address(at);
  (words + 8).storeReleaseInt64(1);
  (words + 16).storeReleaseInt64(1 + wait(words));
  while (true) {}
}

/// A function without the heap ends before a kill ends its isolate.
Future<void> main() async {
  final words = Address.allocate(24)..fill(24);
  final isolate = await Isolate.spawn(_waitAt, words.value);
  final ended = ReceivePort();
  isolate.addOnExitListener(ended.sendPort);
  while ((words + 8).loadAcquireInt64() == 0) {}
  isolate.kill(priority: Isolate.immediate);
  await Future<void>.delayed(const Duration(milliseconds: 50));
  print((words + 16).loadAcquireInt64());
  words.storeReleaseInt64(1);
  await ended.first;
  print((words + 16).loadAcquireInt64());
  words.free();
}
