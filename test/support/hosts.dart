import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/image.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';

import 'process.dart';

export 'process.dart' show Run;

/// A system that programs are run on.
///
/// An explicitly requested local Linux target runs without Docker.
/// Linux images run in disposable containers with the test's work mounted.
/// `DARTC_LINUX_ARM64` and `DARTC_LINUX_X64` can also name running containers.
final class const Host._(
  final Target target, {
  final String? _container,
  final String? _image,
}) {
  /// Those that the execution tests use.
  static final List<Host> all = fromEnvironment(Platform.environment);

  /// A required local target, the configured targets, or the existing default.
  static List<Host> fromEnvironment(Map<String, String> environment) {
    final required = environment['DARTC_NATIVE_TARGET'];
    final listed = environment['DARTC_TARGETS'];
    if (required != null) {
      if (listed != null) {
        throw StateError('Set DARTC_NATIVE_TARGET or DARTC_TARGETS, not both.');
      }
      final target = Target.values.asNameMap()[required];
      if (target == null) {
        throw StateError('Unknown DARTC_NATIVE_TARGET: "$required".');
      }
      return [requireNative(target)];
    }
    if (listed == null) return [?local];
    return [
      for (final name in listed.split(','))
        _of(Target.values.byName(name), environment),
    ];
  }

  /// The one that tests run on, if programs can be made for it.
  static final Host? local = Platform.isMacOS
      ? const Host._(Target.macosArm64)
      : null;

  /// This machine regardless of the default test target list.
  static Host? get native => switch (hostTarget) {
    final target? => Host._(target),
    null => null,
  };

  /// Refuses a required local run if either Dart or the OS has the wrong ABI.
  static Host requireNative(Target target) {
    final actual = hostTarget;
    if (actual != target) {
      throw StateError(
        'Native execution requires ${target.name}; '
        'Dart is running on ${actual?.name ?? 'an unsupported host'}.',
      );
    }
    final expected = switch (target) {
      .macosArm64 => 'Darwin arm64',
      .linuxArm64 => 'Linux aarch64',
      .linuxX64 => 'Linux x86_64',
    };
    final result = Process.runSync('uname', ['-sm']);
    final reported = '${result.stdout}'.trim();
    if (result.exitCode != 0 || reported != expected) {
      throw StateError(
        'Native execution requires $expected; uname reported "$reported".',
      );
    }
    return Host._(target);
  }

  static Host _of(Target target, Map<String, String> environment) {
    if (target == .macosArm64) return const Host._(Target.macosArm64);
    final variable = 'DARTC_${target.label.toUpperCase()}';
    final image = environment['${variable}_IMAGE'];
    if (image != null) return Host._(target, image: image);
    final container = environment[variable];
    return container == null
        ? throw StateError('Set ${variable}_IMAGE or $variable.')
        : Host._(target, container: container);
  }

  /// Why programs cannot run anywhere, or null where they can.
  static String? get missing => all.isEmpty
      ? 'no execution host; select DARTC_NATIVE_TARGET or DARTC_TARGETS'
      : null;

  /// What Docker gives for programs that crash, instead of negative numbers.
  static const _signals = {132, 133, 134, 135, 136, 139};

  bool get isLinux => target.system == .linux;

  /// Writes the program that [module] is, which starts with [entry], to [path].
  void write(LirModule module, String path, {required String entry}) {
    final code = emitCode(module, target: target, entry: entry);
    writeProgram(
      isLinux
          ? linkElf(code, entry: linuxEntrySymbol)
          : linkMacho(code, entry: entry, identifier: 'dartc-test'),
      path,
    );
  }

  /// Runs the C compiler in the directory [place].
  Future<Run> compileC(
    List<String> arguments,
    String place, {
    bool isCpp = false,
  }) => _bounded(
    [
      isLinux ? (isCpp ? 'g++' : 'gcc') : (isCpp ? 'clang++' : 'clang'),
      ...arguments,
    ],
    place: place,
    limit: const Duration(minutes: 1),
  );

  /// Builds a library of [c] at [path].
  Future<void> buildLibrary(String c, String path) async {
    final source = '$path.c';
    File(source).writeAsStringSync(c);
    final built = await compileC([
      '-shared',
      '-fPIC',
      // Compilers differ in whether they do without rounding.
      '-ffp-contract=off',
      '-o',
      path,
      source,
    ], File(path).parent.path);
    if (built.code != 0) throw StateError(built.errors);
  }

  /// Runs the program at [path], for [limit] at most. The code is negative if a
  /// signal ends it. [stackKiB] limits its stack, when given.
  Future<Run> run(
    String path, {
    List<String> arguments = const [],
    String? place,
    String input = '',
    Map<String, String> environment = const {},
    Duration? limit,
    int? stackKiB,
  }) async {
    final executable = File(path).absolute.path;
    final control = Directory.systemTemp.createTempSync('dartc-native-');
    try {
      return await _bounded(
        [
          if (stackKiB != null) ...[
            '/bin/sh',
            '-c',
            r'ulimit -s "$1" || exit; shift; exec "$@"',
            'dartc-test',
            '$stackKiB',
          ],
          executable,
          ...arguments,
        ],
        place: place ?? control.resolveSymbolicLinksSync(),
        limit: limit ?? const Duration(seconds: 30),
        executable: executable,
        input: input,
        environment: environment,
      );
    } finally {
      control.deleteSync(recursive: true);
    }
  }

  static const _containerEntry = r'''
cd "$1" || { printf 'Native test work directory is not mounted: %s\n' "$1" >&2; exit 125; }
if [ -n "$2" ] && [ ! -x "$2" ]; then
  printf 'Native test executable is not mounted: %s\n' "$2" >&2
  exit 125
fi
seconds=$3
shift 3
if [ -z "$seconds" ]; then
  exec "$@"
fi
group=$(mktemp) || exit
trap 'rm -f "$group"' EXIT
timeout --verbose -k 1s "$seconds" /bin/sh -c '
  printf "%s\n" "$PPID" > "$1"
  shift
  exec "$@"
' dartc-test "$group" "$@"
status=$?
if read -r group_id < "$group" && kill -KILL "-$group_id" 2>/dev/null; then
  printf 'Native test cleanup found a surviving descendant\n' >&2
  exit 125
fi
exit "$status"
''';

  /// Runs [command] here or in this host's container, in [place].
  Future<Run> _bounded(
    List<String> command, {
    required String place,
    required Duration limit,
    String? executable,
    String input = '',
    Map<String, String> environment = const {},
  }) async {
    final container = _container;
    final image = _image;
    if (container == null && image == null) {
      return runBounded(
        command,
        workingDirectory: place,
        environment: environment,
        input: input,
        limit: limit,
      );
    }
    final name = 'dartc-test-$pid-${_containers++}';
    try {
      final (:code, :output, :errors) = await runBounded(
        _docker(command, name, place, executable, limit, environment),
        workingDirectory: place,
        input: input,
        limit: limit + Duration(seconds: container == null ? 0 : 2),
      );
      if (code == 125 &&
          (errors.contains('is not mounted:') ||
              errors.contains('found a surviving descendant'))) {
        throw StateError(errors);
      }
      if (errors.contains('timeout: sending signal ')) {
        throw StateError('Running exceeded $limit: $errors');
      }
      return (
        code: _signals.contains(code) ? 128 - code : code,
        output: output,
        errors: errors,
      );
    } on StateError {
      if (image != null) await Process.run('docker', ['rm', '-f', name]);
      rethrow;
    }
  }

  /// The Docker command that runs [command] in this host's container.
  List<String> _docker(
    List<String> command,
    String name,
    String place,
    String? executable,
    Duration limit,
    Map<String, String> environment,
  ) {
    final container = _container;
    final checkout = Directory.current.path;
    return [
      'docker',
      if (container != null)
        'exec'
      else ...[
        'run',
        '--rm',
        '--init',
        '--name',
        name,
        '--pull=never',
        '--platform=linux/${target.architecture == .x64 ? 'amd64' : 'arm64'}',
        '--network=none',
        '--read-only',
        '--tmpfs',
        '/tmp',
        '-v',
        '$checkout:$checkout:ro',
        for (final root in {
          _workRoot(place),
          if (executable != null) _workRoot(File(executable).parent.path),
        })
          if (root != checkout && !root.startsWith('$checkout/')) ...[
            '-v',
            '$root:$root',
          ],
      ],
      '-i',
      for (final MapEntry(:key, :value) in environment.entries) ...[
        '-e',
        '$key=$value',
      ],
      container ?? _image!,
      '/bin/sh',
      '-c',
      _containerEntry,
      'dartc-test',
      place,
      executable ?? '',
      if (container == null) '' else '${limit.inMilliseconds / 1000}s',
      ...command,
    ];
  }

  /// How many containers this isolate has named.
  static var _containers = 0;

  static String _workRoot(String path) {
    final temp = '${Directory.systemTemp.resolveSymbolicLinksSync()}/';
    return path.startsWith(temp)
        ? '$temp${path.substring(temp.length).split('/').first}'
        : path;
  }
}
