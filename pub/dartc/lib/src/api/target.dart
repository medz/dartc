/// What programs run on. Others can be added, so a `switch` needs a `_`.
enum OperatingSystem({final bool isMobile = false}) {
  macos(),
  ios(isMobile: true),

  /// The iOS that Xcode runs on a Mac. Its files name another platform.
  iosSimulator(isMobile: true),
  linux(),
  android(isMobile: true),
  windows();

  String get label => this == .iosSimulator ? 'ios_simulator' : name;
}

/// The processors that programs run on. Others can be added.
enum Architecture() {
  arm64,
  x64,
}

/// What programs are compiled for. Others can be added.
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

  /// Whether dartc makes libraries of this [kind] for it, or executables
  /// without one. An app is what runs on a mobile system. Its build links and
  /// signs the code of dartc.
  bool makes(LibraryKind? kind) => switch (kind) {
    null => !system.isMobile,
    .shared => !system.isMobile || system == .android,
    .object || .static => true,
  };

  /// What it is called in commands, and by the SDK.
  String get label => '${system.label}_${architecture.name}';
}

/// What can be made of a library. Others can be added.
enum LibraryKind() {
  object,
  static,
  shared,
}
