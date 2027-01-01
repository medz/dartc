import 'dart:ffi' show Abi;

import 'target.dart';

/// How to compile. The options that the command line has, too, have the same
/// names there.
final class const CompileOptions({
  final Target? _target,

  /// Whether the program is optimized, which it only needs to be fast.
  final bool optimize = true,

  /// What `String.fromEnvironment` and the like know.
  final Map<String, String> define = const {},

  /// Whether programs check assertions.
  final bool enableAsserts = false,

  /// Whether executables and shared libraries name their functions for tools
  /// like profilers.
  final bool symbols = false,

  /// Whether each thread of a host that calls a library has an isolate of its
  /// own, with its own variables. Else all share one, and take turns.
  final bool isolatePerThread = false,

  /// The most threads, 1 or more, that share independent work of the program,
  /// the calling one among them. Without a number it depends on the work and on
  /// the processors that are free.
  final int? threads,

  /// Whether what is built for Linux may need the C library of the system. Else
  /// whatever needs it is an error.
  final bool libc = true,
}) {
  /// What the result runs on: this machine, unless another target was given.
  Target get target =>
      _target ??
      hostTarget ??
      (throw UnsupportedError('dartc builds no programs for this machine.'));
}

/// What this machine runs, if it is supported.
Target? get hostTarget => switch (Abi.current()) {
  .macosArm64 => .macosArm64,
  .macosX64 => .macosX64,
  .linuxArm64 => .linuxArm64,
  .linuxX64 => .linuxX64,
  .windowsArm64 => .windowsArm64,
  .windowsX64 => .windowsX64,
  _ => null,
};
