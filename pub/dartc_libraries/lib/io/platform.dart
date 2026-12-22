part of 'io.dart';

/// What a program can know about where it runs.
abstract final class Platform() {
  static final int numberOfProcessors = processorCount();
  static final String pathSeparator = '/';
  static String get lineTerminator => '\n';

  static final String operatingSystem = system.isDarwin
      ? system.isMobile
            ? 'ios'
            : 'macos'
      : system.isMobile
      ? 'android'
      : 'linux';
  static final String operatingSystemVersion = systemVersion();
  static final String localHostname = hostName();

  /// The version of the language and of the libraries, and what `dart:ffi`
  /// calls the machine.
  static final String version =
      '${const String.fromEnvironment('dart.version', defaultValue: '3.14.0')}'
      ' on "${operatingSystem}_${system.isArm64 ? 'arm64' : 'x64'}"';

  static final bool isLinux = !system.isDarwin && !system.isMobile;
  static final bool isMacOS = system.isDarwin && !system.isMobile;
  static bool isWindows = false;
  static final bool isAndroid = !system.isDarwin && system.isMobile;
  static final bool isIOS = system.isDarwin && system.isMobile;
  static final bool isFuchsia = false;

  /// The language and region of the user, such as `en_US.UTF-8`.
  static String get localeName {
    for (final name in const ['LC_ALL', 'LC_MESSAGES', 'LANG']) {
      if (system.environment[name] case final locale? when locale.isNotEmpty) {
        return locale;
      }
    }
    return 'C';
  }

  /// The variables that the program started with. Cannot be changed.
  static final Map<String, String> environment = Map.unmodifiable(
    system.environment,
  );

  /// How the program was started, which may be a relative path.
  static final String executable = programName() ?? resolvedExecutable;

  /// The absolute path of the program, without links.
  static final String resolvedExecutable = programPath();

  /// The program, since a compiled one has no script.
  static final Uri script = Uri.base.resolveUri(Uri.file(executable));

  /// What stands before a script, which a compiled program has not.
  static List<String> get executableArguments => [];

  static String? get packageConfig => null;
}
