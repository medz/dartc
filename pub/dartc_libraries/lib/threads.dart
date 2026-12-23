/// Which isolate C is in on each thread, once C has functions for that.
library;

import 'package:dartc_libraries/primitives.dart';

/// Holds one more than the key of the threads, or 0.
int get _keyPlace => sharedWord() + 8;

/// Puts this thread into the isolate that runs.
void joinThread() {
  if (loadInt64(_keyPlace) == 0) {
    final key = allocateMemory(8);
    store64(key, 0);
    makeThreadKey(key);
    // Another isolate can be first. Its key counts.
    compareExchange(_keyPlace, 0, loadInt64(key) + 1);
    freeMemory(key);
  }
  final isolate = currentIsolate();
  enterThread(isolate == 0 ? 1 : isolate);
}

/// Puts this thread into [isolate], or into none if that is 0. A thread that no
/// isolate knows can call this.
void enterThread(int isolate) =>
    setThreadValue(loadInt64(_keyPlace) - 1, isolate);
