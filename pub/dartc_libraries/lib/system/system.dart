/// What the libraries ask of the operating system: calls of libSystem on macOS,
/// of the Windows API, and of the kernel on Linux, so that a static program
/// needs no C library.
///
/// A call that fails returns the negated error code.
library;

import 'dart:convert' show utf8;
import 'dart:ffi' hide Size;
import 'dart:math' show max, min;

import 'package:dartc_libraries/bytes.dart';
import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/system/c_string.dart';
import 'package:dartc_libraries/system/calendar.dart';
import 'package:dartc_libraries/utf8.dart';

part 'android_names.dart';
part 'directories.dart';
part 'environment.dart';
part 'errors.dart';
part 'features.dart';
part 'file_status.dart';
part 'files.dart';
part 'interfaces.dart';
part 'linux.dart';
part 'macos.dart';
part 'machine.dart';
part 'memory.dart';
part 'messages.dart';
part 'name_packets.dart';
part 'names.dart';
part 'polling.dart';
part 'processes.dart';
part 'random.dart';
part 'signals.dart';
part 'sockets.dart';
part 'terminal.dart';
part 'time_zone.dart';
part 'windows.dart';
part 'windows_changes.dart';
part 'windows_directories.dart';
part 'windows_files.dart';
part 'windows_input.dart';
part 'windows_machine.dart';
part 'windows_network.dart';
part 'windows_processes.dart';
part 'windows_signals.dart';
part 'windows_socket_calls.dart';
part 'windows_sockets.dart';
part 'windows_text.dart';
part 'windows_waits.dart';
part 'zone_file.dart';
part 'zone_rule.dart';

/// Waits for [nanoseconds], or less if a signal arrives.
void sleep(int nanoseconds) {
  if (isWindows) return _sleepOnWindows(nanoseconds);
  final time = Bytes(16)
    ..set64(0, nanoseconds ~/ 1000000000)
    ..set64(8, nanoseconds % 1000000000);
  isDarwin
      ? _nanosleep(addressOf(time), 0)
      : systemCall(_Call.nanosleep, addressOf(time), 0);
}
