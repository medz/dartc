/// The services that programs ask of the system. Systems that share them
/// share the format of objects and images as well.
enum Kernel() {
  /// Calls of libSystem, and Mach-O.
  darwin,

  /// System calls, and ELF.
  linux,

  /// The Windows API, and COFF with PE images.
  windows,
}

enum OperatingSystem(final Kernel kernel, {final bool isMobile = false}) {
  macos(.darwin),
  ios(.darwin, isMobile: true),

  /// The iOS that Xcode runs on a Mac. Its files name another platform.
  iosSimulator(.darwin, isMobile: true),
  linux(.linux),
  android(.linux, isMobile: true),
  windows(.windows);

  String get label => this == .iosSimulator ? 'ios_simulator' : name;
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
  iosArm64(.ios, .arm64),
  iosSimulatorArm64(.iosSimulator, .arm64),
  linuxArm64(.linux, .arm64),
  linuxX64(.linux, .x64),
  androidArm64(.android, .arm64),
  androidX64(.android, .x64),
  windowsArm64(.windows, .arm64),
  windowsX64(.windows, .x64);

  Kernel get kernel => system.kernel;

  /// Whether dartc makes libraries of this [kind] for it, or executables
  /// without one. An app is what runs on a mobile system. Its build links and
  /// signs the code of dartc.
  bool makes(LibraryKind? kind) => switch (kind) {
    null => !system.isMobile,
    .shared => !system.isMobile || kernel == .linux,
    .object || .static => true,
  };

  /// What it is called in commands, and by the SDK.
  String get label => '${system.label}_${architecture.name}';
}

/// What can be made of a library.
enum LibraryKind() {
  object,
  static,
  shared,
}
