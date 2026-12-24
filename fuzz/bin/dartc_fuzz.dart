import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:dartc_fuzz/fuzz.dart';

const _usage = '''
Usage: dart run dartc_fuzz [--seconds <n>] [--seed <first>]

Compares generated programs built by dartc with the official dart until the
time is up. Each disagreement is reduced and saved to test/programs, with
what the official dart printed. The compiler always checks its asserts.''';

Future<void> main(List<String> arguments) async {
  if (!_asserts) return _withAsserts(arguments);
  var seconds = 60;
  var seed = Random().nextInt(1 << 32);
  for (var i = 0; i < arguments.length; i += 2) {
    final value = i + 1 < arguments.length
        ? int.tryParse(arguments[i + 1])
        : null;
    switch (arguments[i]) {
      case '--seconds' when value != null:
        seconds = value;
      case '--seed' when value != null:
        seed = value;
      default:
        stderr.writeln(_usage);
        exit(64);
    }
  }
  final work = Directory.systemTemp.createTempSync('dartc-fuzz-');
  final judge = Judge(work);
  final refusals = <String, int>{};
  var agreed = 0, failed = 0;
  final end = DateTime.now().add(Duration(seconds: seconds));
  try {
    for (; DateTime.now().isBefore(end); seed++) {
      switch (await judge.judge(generate(seed))) {
        case Agreed():
          agreed++;
        case Refused(:final reason):
          refusals[reason] = (refusals[reason] ?? 0) + 1;
        case Invalid(:final errors):
          stderr.writeln('Seed $seed made an invalid program:\n$errors');
          failed++;
        case Disagreed(:final difference):
          stderr.writeln('Seed $seed: $difference');
          await _save(judge, seed);
          failed++;
      }
    }
  } finally {
    work.deleteSync(recursive: true);
  }
  stdout.writeln('$agreed agreed, $failed failed, up to seed $seed.');
  for (final MapEntry(:key, :value)
      in refusals.entries.toList()..sort((a, b) => b.value - a.value)) {
    stdout.writeln('$value refused: $key');
  }
  if (agreed == 0 && failed == 0) {
    stderr.writeln('dartc built no generated program.');
  }
  if (failed > 0 || agreed == 0) exitCode = 1;
}

/// Whether this process checks asserts. Without them a wrong intermediate form
/// of a program goes unseen where its output happens to be right.
bool get _asserts {
  var checked = false;
  assert(checked = true);
  return checked;
}

/// Runs this again in a process that checks asserts, which `dart run` does not
/// ask for.
Future<void> _withAsserts(List<String> arguments) async {
  final process = await Process.start(Platform.resolvedExecutable, [
    '--enable-asserts',
    Platform.script.toFilePath(),
    ...arguments,
  ], mode: .inheritStdio);
  exitCode = await process.exitCode;
}

/// Saves the reduced program of [seed] as a regression.
Future<void> _save(Judge judge, int seed) async {
  final source = await judge.reduce(generate(seed));
  final package = await Isolate.resolvePackageUri(
    Uri.parse('package:dartc_fuzz/fuzz.dart'),
  );
  final path = package!.resolve('../../test/programs/fuzz_$seed').toFilePath();
  File('$path.dart')
      .writeAsStringSync('// Found by dart run dartc_fuzz.\n$source');
  final official = await Process.run(Platform.resolvedExecutable, [
    'run',
    '$path.dart',
  ]);
  File('$path.out').writeAsStringSync('${official.stdout}');
  stderr.writeln('Saved $path.dart');
}
