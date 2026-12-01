import 'dart:ffi' show Abi;

import 'optimization.dart';
import 'target.dart';

/// How to compile.
final class const CompileOptions({
  final Target target = .macosArm64,

  /// How the program obtains its TLS implementation when it uses secure sockets.
  final TlsProvider tlsProvider = .system,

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
});

/// The TLS implementation used by a compiled program or library.
enum TlsProvider(final String option) {
  /// Opens the compatible libraries supplied by the target system.
  system('system'),

  /// Includes BoringSSL in the artifact when its code needs TLS.
  boringSsl('boringssl'),
}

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
