part of 'io.dart';

/// What a program can know about where it runs.
abstract final class Platform() {
  static final int numberOfProcessors = processorCount();
  static final String pathSeparator = isWindows ? r'\' : '/';
  static String get lineTerminator => isWindows ? '\r\n' : '\n';

  static final String operatingSystem = system.isDarwin
      ? system.isMobile
            ? 'ios'
            : 'macos'
      : system.isWindows
      ? 'windows'
      : system.isMobile
      ? 'android'
      : 'linux';
  static final String operatingSystemVersion = systemVersion();
  static final String localHostname = hostName();

  /// The version of the language, and what `dart:ffi` calls the machine.
  static final String version =
      '${const String.fromEnvironment('dart.version')}'
      ' on "${operatingSystem}_${system.isArm64 ? 'arm64' : 'x64'}"';

  // Each is a constant of the target, so what a program does only on other
  // systems is not in it.
  static bool get isLinux =>
      !system.isDarwin && !system.isMobile && !system.isWindows;
  static bool get isMacOS => system.isDarwin && !system.isMobile;
  static bool get isWindows => system.isWindows;
  static bool get isAndroid => !system.isDarwin && system.isMobile;
  static bool get isIOS => system.isDarwin && system.isMobile;
  static bool get isFuchsia => false;

  // The interface has it, although nobody can change the system.
  static set isWindows(bool value) =>
      throw UnsupportedError('A program cannot change its system');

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
  static final Map<String, String> environment = system.isWindows
      ? _WindowsVariables(system.environment)
      : Map.unmodifiable(system.environment);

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

/// Variables whose names have no case. The map has them in capitals.
final class _WindowsVariables(final Map<String, String> _values)
    extends UnmodifiableMapBase<String, String> {
  // `contains` of the keys is as `containsKey`, which `Map.keys` says it is.
  @override
  Iterable<String> get keys => _WindowsNames(this);

  @override
  String? operator [](Object? key) =>
      key is String ? _values[key.toUpperCase()] : null;

  @override
  bool containsKey(Object? key) =>
      key is String && _values.containsKey(key.toUpperCase());
}

final class _WindowsNames(final _WindowsVariables _variables)
    extends Iterable<String> {
  @override
  Iterator<String> get iterator => _variables._values.keys.iterator;

  @override
  int get length => _variables._values.length;

  @override
  bool contains(Object? element) => _variables.containsKey(element);
}
