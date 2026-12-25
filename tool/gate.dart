import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_digest/dartc_digest.dart';

import 'count.dart';
import 'gate_limits.dart' show limitsFile;
import 'gate_measure.dart';
import 'gate_rules.dart';

export 'gate_rules.dart' show judge;

const _usage = '''
Usage: dart tool/gate.dart [--compiler=<checkout>] [--out=<file>]
                           [--against=<commit> | --base=<file>]
                           [--release=<file>] [--large]

Builds dartc from <checkout>, this one by default, and measures the bytes of
what it builds and the instructions that DynamoRIO counts. The programs are
always those of this checkout. With --against, it measures that commit too,
once: what it measured is kept in DARTC_MEASURE_CACHE, build/measure by
default, for every later run. --base takes the file that --out wrote instead.
With either, it fails if this one is larger or slower than bench/README.md
allows, or grew over a limit of bench/gate/limits.json. With --release, the file
of the latest release, it also fails if the rises since that release add up to
more. With --large, it also counts what building the compiler and dart_style
executes, which takes some ten minutes and never fails. Needs Linux x64, gdb,
gcc, curl, GNU time, nm, objdump and
taskset.''';

/// What commits accept, each in a file of its own, so that none conflicts with
/// another: the reason in `why`, and by how much each value may grow.
const _accepted = 'bench/gate/accepted';

/// The limits of [checkout], as [Limits.of] takes them.
Object? _readLimits(Directory checkout) {
  final file = File('${checkout.path}/$limitsFile');
  return file.existsSync() ? jsonDecode(file.readAsStringSync()) : null;
}

Future<void> main(List<String> arguments) async {
  String? option(String name) => arguments
      .where((a) => a.startsWith('--$name='))
      .firstOrNull
      ?.substring(name.length + 3);
  final options = ['compiler', 'out', 'base', 'against', 'release'];
  final large = arguments.contains('--large');
  final against = option('against'), base = option('base');
  if (!Platform.isLinux ||
      against != null && base != null ||
      arguments.any(
        (a) => a != '--large' && !options.any((o) => a.startsWith('--$o=')),
      )) {
    stderr.writeln(_usage);
    exit(64);
  }
  final checkout = Directory(option('compiler') ?? '.').absolute;
  final cache = Directory(
    Platform.environment['DARTC_MEASURE_CACHE'] ?? 'build/measure',
  ).absolute..createSync(recursive: true);
  final counter = await Counter.prepare(cache);
  Map<String, Object?>? read(String? path) => path == null
      ? null
      : jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
  final before = against == null
      ? read(base)
      : await _measureCommit(against, counter, cache, large: large);
  final result = <String, Object?>{
    ...await measure(checkout, counter, large: large),
    'accepted': _readAccepted(checkout),
    'limits': _readLimits(checkout),
  };
  final out = option('out');
  if (out != null) {
    File(out).writeAsStringSync('${_encode(result)}\n');
  }
  _report(tableOf(before, result));
  if (before == null) return;
  _reportFixes(before, result);
  final (:failures, :moves) = judge(before, result, read(option('release')));
  if (failures.isEmpty) return;
  _report('\n${failures.join('\n')}');
  exitCode = 1;
  if (moves.isEmpty) return;
  _report(
    '\nTo accept the rises over other commits, say why in a file of its own, '
    '$_accepted/<name of the change>.json:'
    '\n\n```json\n${_encode({'why': '<the reason>', ...moves})}\n```',
  );
}

/// Lists what [after] fixes that [before] does not and that may pass a limit.
void _reportFixes(Map<String, Object?> before, Map<String, Object?> after) {
  final former = before['accepted'] as Map<String, Object?>;
  for (final MapEntry(:key, :value)
      in (after['accepted'] as Map<String, Object?>).entries) {
    if (value case {'fixes': final String what} when !former.containsKey(key)) {
      _report(
        '\n$key may pass the limits for $what: ${valuesOf(value, 'bytes')}',
      );
    }
  }
}

/// What the gate measures of the commit [revision], from [cache] when it
/// measured it before with the same programs and the same gate.
Future<Map<String, Object?>> _measureCommit(
  String revision,
  Counter counter,
  Directory cache, {
  required bool large,
}) async {
  final commit = (await output([
    'git',
    'rev-parse',
    '--verify',
    '$revision^{commit}',
  ])).trim();
  final inputs = [
    'tool/gate.dart',
    'tool/gate_measure.dart',
    'tool/gate_rules.dart',
    'tool/count.dart',
    'pubspec.lock',
    for (final directory in ['bench', 'bench/gate', 'bench/programs'])
      ...Directory(directory)
          .listSync()
          .whereType<File>()
          .map((f) => f.path)
          .where((path) => path.endsWith('.dart')),
  ]..sort();
  final digest = hexOf(
    sha256(
      Uint8List.fromList([
        for (final path in inputs) ...File(path).readAsBytesSync(),
      ]),
    ),
  );
  final kept = File(
    '${cache.path}/$commit-${digest.substring(0, 16)}'
    '${large ? '-large' : ''}.json',
  );
  if (!kept.existsSync()) {
    // Always the same place, as a path is part of what is measured.
    final checkout = Directory('build/against').absolute;
    Future<void> remove() =>
        Process.run('git', ['worktree', 'remove', '--force', checkout.path]);
    await remove();
    await output(['git', 'worktree', 'add', '--detach', checkout.path, commit]);
    final dart = Platform.resolvedExecutable;
    await output([dart, 'pub', 'get'], directory: checkout.path);
    // Compilers up to 0.8.6 are built with patched dependencies.
    if (Directory('${checkout.path}/patches').existsSync()) {
      await output([
        dart,
        'run',
        'patchwork',
        'apply',
      ], directory: checkout.path);
    }
    final result = <String, Object?>{
      ...await measure(checkout, counter, large: large),
      'accepted': _readAccepted(checkout),
      'limits': _readLimits(checkout),
    };
    kept.writeAsStringSync('${_encode(result)}\n');
    await remove();
  }
  return jsonDecode(kept.readAsStringSync()) as Map<String, Object?>;
}

/// The files of [_accepted] in [checkout].
Map<String, Object?> _readAccepted(Directory checkout) {
  final directory = Directory('${checkout.path}/$_accepted');
  final accepted = <String, Object?>{};
  if (!directory.existsSync()) return accepted;
  for (final file in directory.listSync().whereType<File>()) {
    final name = file.uri.pathSegments.last;
    if (!name.endsWith('.json')) continue;
    final entry = jsonDecode(file.readAsStringSync());
    if (entry case {'why': final String why}
        when why.trim().isNotEmpty && !why.startsWith('<')) {
      accepted[name] = entry;
    } else {
      stderr.writeln('$_accepted/$name does not say why.');
      exit(1);
    }
  }
  return accepted;
}

String _encode(Object? value) =>
    const JsonEncoder.withIndent('  ').convert(value);

/// Prints [text] and adds it to the summary of a CI job.
void _report(String text) {
  stdout.writeln(text);
  final summary = Platform.environment['GITHUB_STEP_SUMMARY'];
  if (summary != null) {
    File(summary).writeAsStringSync('$text\n', mode: FileMode.append);
  }
}
