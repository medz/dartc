/// What the libraries ask of the operating system. A call that fails returns
/// the negated error code.
library;

import 'dart:ffi';

import 'package:dartc_libraries/primitives.dart';

part 'linux.dart';
part 'macos.dart';

/// Waits for [nanoseconds], or less if a signal arrives.
void sleep(int nanoseconds) {
  final time = Bytes(16)
    ..set64(0, nanoseconds ~/ 1000000000)
    ..set64(8, nanoseconds % 1000000000);
  isMacOS
      ? _nanosleep(addressOf(time), 0)
      : systemCall(_Call.nanosleep, addressOf(time), 0);
}
