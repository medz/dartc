/// What `dartc:thread` needs to start threads. Few programs do that, so this is no
/// part of `system.dart`.
library;

import 'package:dartc_libraries/primitives.dart';

// The compiler calls this.
// ignore: unused_element
int _startThread(int code, int argument) {
  final thread = openThread(code, argument);
  return thread == 0 ? throw OutOfMemoryError() : thread;
}

void joinThread(int thread) => awaitThread(thread);
