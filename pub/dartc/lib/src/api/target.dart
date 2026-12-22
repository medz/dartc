/// The services that programs ask of the system. Systems that share them
/// share the format of objects and images as well.
enum Kernel() {
  /// Calls of libSystem, and Mach-O.
  darwin,

  /// System calls, and ELF.
  linux,
}

enum OperatingSystem(final Kernel kernel) {
  macos(.darwin),
  linux(.linux),
}

enum Architecture() {
  arm64,
  x64,
}

/// What programs are compiled for.
///
/// Everything that depends on the target follows from the parts, so a new
/// target is one more value here if its kernel and architecture are known.
enum Target(final OperatingSystem system, final Architecture architecture) {
  macosArm64(.macos, .arm64),
  macosX64(.macos, .x64),
  linuxArm64(.linux, .arm64),
  linuxX64(.linux, .x64);

  Kernel get kernel => system.kernel;

  /// What it is called in commands, and by the SDK.
  String get label => '${system.name}_${architecture.name}';
}
