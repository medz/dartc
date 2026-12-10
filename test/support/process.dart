/// Runs native commands bounded in time, with their descendants.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'trampoline.dart' show failure;

/// What a command did. A negative code is the signal that ended it.
typedef Run = ({int code, String output, String errors});

/// Runs [command] in its own process group in [workingDirectory] for at most
/// [limit], with [input] as its standard input.
///
/// Fails if the command cannot start, outlives [limit] or leaves a process of
/// its group running. With [fullStdout], its standard output is a pipe that is
/// already full and nonblocking.
Future<Run> runBounded(
  List<String> command, {
  required String workingDirectory,
  Map<String, String> environment = const {},
  String input = '',
  Duration limit = const Duration(seconds: 30),
  bool fullStdout = false,
}) async {
  final rerun = [
    'cd ${_quote(workingDirectory)} &&',
    for (final MapEntry(:key, :value) in environment.entries)
      '$key=${_quote(value)}',
    ...command.map(_quote),
  ].join(' ');
  final process = await Process.start(
    await _trampoline,
    [if (fullStdout) '--full-stdout', '--', ...command],
    workingDirectory: workingDirectory,
    environment: environment,
  );
  const text = Utf8Decoder(allowMalformed: true);
  final output = process.stdout.transform(text).join();
  final errors = process.stderr.transform(text).join();
  process.stdin.add(utf8.encode(input));
  process.stdin.close().ignore();
  var expired = false;
  final code = await process.exitCode.timeout(
    limit,
    onTimeout: () {
      expired = _killGroup(process.pid);
      return process.exitCode;
    },
  );
  final survived = !expired && _killGroup(process.pid);
  final (ran, told) = (await output, await errors);
  if (code == 127 && told.startsWith(failure)) {
    throw StateError('Startup failed: $told\nRerun: $rerun');
  }
  if (expired) throw StateError('Running exceeded $limit.\nRerun: $rerun');
  if (survived) {
    throw StateError('Cleanup found a surviving descendant.\nRerun: $rerun');
  }
  return (code: code, output: ran, errors: told);
}

final _kill = DynamicLibrary.process()
    .lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>(
      'kill',
    );

/// Kills the process group [group] and tells whether it had a process.
bool _killGroup(int group) =>
    _kill(-group, ProcessSignal.sigkill.signalNumber) == 0;

String _quote(String word) => RegExp(r'^[\w@%+=:,./-]+$').hasMatch(word)
    ? word
    : "'${word.replaceAll("'", r"'\''")}'";

/// The trampoline, compiled once for its source and this Dart SDK.
final Future<String> _trampoline = _compileTrampoline();

Future<String> _compileTrampoline() async {
  final source = File('test/support/trampoline.dart').absolute;
  final digest = sha256.convert([
    ...source.readAsBytesSync(),
    ...utf8.encode(Platform.version),
  ]);
  final executable = File(
    '${Directory.systemTemp.path}/dartc-test-trampoline-$digest',
  );
  if (executable.existsSync()) return executable.path;
  final staged = Directory.systemTemp.createTempSync('dartc-test-');
  try {
    final built = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'exe',
      '--verbosity=error',
      source.path,
      '-o',
      '${staged.path}/trampoline',
    ]);
    if (built.exitCode != 0) {
      throw StateError('Cannot compile ${source.path}: ${built.stderr}');
    }
    // A concurrent run may publish the same executable first.
    File('${staged.path}/trampoline').renameSync(executable.path);
    return executable.path;
  } finally {
    staged.deleteSync(recursive: true);
  }
}
