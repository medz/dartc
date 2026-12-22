/// What the libraries ask of the operating system: calls of libSystem on macOS
/// and of the kernel on Linux, so that a static program needs no C library.
///
/// A call that fails returns the negated error code.
library;

import 'dart:convert';
import 'dart:ffi' hide Size;

import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/system/c_string.dart';
import 'package:dartc_libraries/system/calendar.dart';

part 'environment.dart';
part 'files.dart';
part 'linux.dart';
part 'macos.dart';
part 'random.dart';
part 'time_zone.dart';
part 'zone_file.dart';
part 'zone_rule.dart';

/// Error codes that the libraries tell apart. Both systems share them.
abstract final class ErrorCode() {
  static const interrupted = 4;
  static const exists = 17;
}

/// The outcome of a libSystem call that returned [result].
int _checked(int result) =>
    result < 0 ? -loadInt32(_errorLocation().address) : result;

/// Waits for [nanoseconds], or less if a signal arrives.
void sleep(int nanoseconds) {
  final time = Bytes(16)
    ..set64(0, nanoseconds ~/ 1000000000)
    ..set64(8, nanoseconds % 1000000000);
  isMacOS
      ? _nanosleep(addressOf(time), 0)
      : systemCall(_Call.nanosleep, addressOf(time), 0);
}
