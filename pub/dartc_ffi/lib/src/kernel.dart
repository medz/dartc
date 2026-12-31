import 'package:dartc/compiler.dart' show Target;

/// The services that programs ask of the system. Systems that share them
/// share the format of objects and images as well.
///
/// Everything else that depends on a target follows from this and from its
/// architecture, so a new one of both kinds is only one more [Target].
enum Kernel() {
  /// Calls of libSystem, and Mach-O.
  darwin,

  /// System calls, and ELF.
  linux,

  /// The Windows API, and COFF with PE images.
  windows,
}

extension TargetKernel on Target {
  Kernel get kernel => switch (system) {
    .macos || .ios || .iosSimulator => .darwin,
    .linux || .android => .linux,
    .windows => .windows,
  };
}
