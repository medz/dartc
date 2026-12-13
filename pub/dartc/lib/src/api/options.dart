import 'dart:ffi' show Abi;

import 'optimization.dart';
import 'target.dart';

/// How to compile.
final class const CompileOptions({
  final Target target = .macosArm64,

  /// What is done to make programs fast.
  final Set<Optimization> optimizations = const {...Optimization.values},

  /// What `String.fromEnvironment` and the like know.
  final Map<String, String> environment = const {},

  /// Whether programs check assertions.
  final bool checksAssertions = false,

  /// Whether programs collect before every allocation.
  final bool collectsAlways = false,

  /// Whether executables and shared libraries name their functions for tools
  /// like profilers.
  final bool namesFunctions = false,

  /// Whether `pub/` builds the functions it supports in
  /// executables, object files and static libraries, and the existing
  /// compiler the rest. The existing compiler builds all of a program that
  /// `pub/` refuses.
  final bool ssa = true,

  /// Whether generated SSA code may run independent work on native threads.
  final bool parallel = false,

  /// Maximum compiler workers for an SSA build. By default the driver
  /// chooses batches for the available work up to the host CPU count.
  final int? workers,
});

/// What this machine runs, if it is supported.
Target? get hostTarget => switch (Abi.current()) {
  .macosArm64 => .macosArm64,
  .linuxArm64 => .linuxArm64,
  .linuxX64 => .linuxX64,
  _ => null,
};

/// What can be made of a library.
enum LibraryKind() {
  object,
  static,
  shared,
}
