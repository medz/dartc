import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/image.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';

/// What a program did.
typedef Run = ({int code, String output, String errors});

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
  ProcessResult compileC(
    List<String> arguments,
    String place, {
    bool isCpp = false,
  }) {
    final control = Directory.systemTemp.createTempSync('dartc-native-');
    try {
      final compiler = isLinux
          ? (isCpp ? 'g++' : 'gcc')
          : (isCpp ? 'clang++' : 'clang');
      final process = Process.runSync(
        'python3',
        _supervise(
          [compiler, ...arguments],
          control: control,
          place: place,
          limit: const Duration(minutes: 1),
        ),
        workingDirectory: place,
      );
      final result = _result(
        process.exitCode,
        '${process.stdout}',
        '${process.stderr}',
      );
      return ProcessResult(
        process.pid,
        result.code,
        result.output,
        result.errors,
      );
    } finally {
      control.deleteSync(recursive: true);
    }
  }

  /// Builds a library of [c] at [path].
  void buildLibrary(String c, String path) {
    final source = '$path.c';
    File(source).writeAsStringSync(c);
    final built = compileC([
      '-shared',
      '-fPIC',
      // Compilers differ in whether they do without rounding.
      '-ffp-contract=off',
      '-o',
      path,
      source,
    ], File(path).parent.path);
    if (built.exitCode != 0) throw StateError('${built.stderr}');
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
    final command = [
      if (stackKiB != null) ...[
        '/bin/sh',
        '-c',
        r'ulimit -s "$1" || exit; shift; exec "$@"',
        'dartc-test',
        '$stackKiB',
      ],
      executable,
      ...arguments,
    ];
    final control = Directory.systemTemp.createTempSync('dartc-native-');
    final work = place ?? control.resolveSymbolicLinksSync();
    final deadline = limit ?? const Duration(seconds: 30);
    final watch = Stopwatch()..start();
    try {
      final launch = Process.start(
        'python3',
        _supervise(
          command,
          control: control,
          executable: executable,
          place: work,
          limit: deadline,
          environment: environment,
        ),
        workingDirectory: work,
      );
      final process = await launch.timeout(
        deadline,
        onTimeout: () {
          unawaited(
            launch.then<void>((child) => child.kill(), onError: (_, _) {}),
          );
          throw StateError('Native test startup exceeded $deadline: $command');
        },
      );
      final outputs = [
        process.stdout.transform(utf8.decoder).join(),
        process.stderr.transform(utf8.decoder).join(),
      ];
      process.stdin.write(input);
      final finished = Future.wait<Object>([
        process.exitCode,
        ...outputs,
        process.stdin.close().then<Object>((_) => true, onError: (_) => false),
      ]);
      final [
        code as int,
        output as String,
        errors as String,
        _,
      ] = await finished.timeout(
        deadline + const Duration(seconds: 6) - watch.elapsed,
        onTimeout: () {
          process.kill();
          throw StateError(
            'Native test supervisor exceeded $deadline: $command',
          );
        },
      );
      return _result(code, output, errors);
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

  List<String> _supervise(
    List<String> command, {
    required Directory control,
    required String place,
    required Duration limit,
    String? executable,
    Map<String, String> environment = const {},
  }) {
    final container = _container;
    final image = _image;
    final name = control.uri.pathSegments
        .where((part) => part.isNotEmpty)
        .last
        .toLowerCase();
    final seconds = limit.inMilliseconds / 1000;
    final checkout = Directory.current.path;
    final program = container == null && image == null
        ? command
        : [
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
            container ?? image!,
            '/bin/sh',
            '-c',
            _containerEntry,
            'dartc-test',
            place,
            executable ?? '',
            if (container == null) '' else '${seconds}s',
            ...command,
          ];
    return [
      File('test/support/run_native.py').absolute.path,
      '--seconds',
      '${seconds + (container == null ? 0 : 2)}',
      if (image != null) ...['--remove-container', name],
      if (container == null && image == null && environment.isNotEmpty) ...[
        '--environment',
        jsonEncode(environment),
      ],
      '--',
      ...program,
    ];
  }

  static String _workRoot(String path) {
    final temp = '${Directory.systemTemp.resolveSymbolicLinksSync()}/';
    return path.startsWith(temp)
        ? '$temp${path.substring(temp.length).split('/').first}'
        : path;
  }

  Run _result(int status, String output, String errors) {
    if (status != 0) throw StateError('Native test supervisor failed: $errors');
    final data = jsonDecode(output) as Map<String, Object?>;
    if (data['failure'] case final String failure) throw StateError(failure);
    String text(String field) =>
        const Utf8Decoder(allowMalformed: true)
            .convert(base64Decode(data[field] as String));
    final code = data['code'] as int;
    return (
      code: (_container != null || _image != null) && _signals.contains(code)
          ? 128 - code
          : code,
      output: text('output'),
      errors: text('errors'),
    );
  }
}
