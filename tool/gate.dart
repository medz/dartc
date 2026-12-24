import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../bench/programs.dart';

const _usage = '''
Usage: dart tool/gate.dart [--compiler=<checkout>] [--out=<file>]
                           [--base=<file> [--release=<file>]]

Builds dartc from <checkout>, this one by default, and measures the bytes of
what it builds and the instructions that callgrind counts. The programs are
always those of this checkout. With --base, the file that --out wrote for an
earlier commit, it fails if this one is larger or slower than
bench/README.md allows. With --release, the file of the latest release, it also
fails if the rises since that release add up to more. Needs Linux, valgrind,
gdb, GNU time, nm and objdump.''';

/// How much the instructions and the allocation of a build may rise in one
/// change, and how much any count may over the changes since a release. In one
/// change the count of a program may not rise.
const _tolerance = 0.005;

/// The functions of the runtime that collect and refill the heap. When they run
/// follows from the sizes of what was allocated before, so a small change of a
/// program or of its input moves their count by several percent. The count of
/// a build leaves them out and shows theirs apart. What the build allocates,
/// which they follow from, is held instead.
const _ofHeap = {
  'collect',
  'countCollections',
  'gatherSpans',
  'keepSpan',
  'refill',
  'remember',
};

/// Where the gate builds. The path is an argument of what it measures, so it
/// is the same for every commit.
const _directory = 'build/gate';

/// Where the state of the heap holds the bytes that were handed out since the
/// last collection, `_spent` in `pub/dartc_runtime/lib/src/heap.dart`.
const _spent = 152;

/// Run by gdb on a program of dartc with names, this prints what it allocated.
const _allocations = '''
import gdb, os

collect, spent = (int(os.environ[n]) for n in ('COLLECT', 'SPENT'))
gdb.execute('set startup-with-shell off')
gdb.execute('unset environment')
gdb.execute('starti')
with open('/proc/%d/maps' % gdb.selected_inferior().pid) as maps:
    base = int(maps.readline().split('-')[0], 16)
total = 0

def add():
    global total
    word = gdb.selected_inferior().read_memory(base + spent, 8)
    total += int.from_bytes(bytes(word), 'little')

class Collect(gdb.Breakpoint):
    def stop(self):
        add()
        return False

Collect('*%d' % (base + collect), internal=True)
gdb.execute('catch syscall exit_group')
gdb.execute('continue')
add()
print('allocated', total)
''';

/// What commits accept, each in a file of its own, so that none conflicts with
/// another: the reason in `why`, and by how much each value may grow.
const _accepted = 'bench/gate/accepted';

typedef _Values = Map<String, int>;

Future<void> main(List<String> arguments) async {
  String? option(String name) => arguments
      .where((a) => a.startsWith('--$name='))
      .firstOrNull
      ?.substring(name.length + 3);
  final options = ['compiler', 'out', 'base', 'release'];
  if (!Platform.isLinux ||
      arguments.any((a) => !options.any((o) => a.startsWith('--$o=')))) {
    stderr.writeln(_usage);
    exit(64);
  }
  final checkout = Directory(option('compiler') ?? '.').absolute;
  final out = option('out');
  final base = option('base');
  final result = <String, Object?>{
    ..._measure(checkout),
    'accepted': _readAccepted(checkout),
  };
  if (out != null) {
    File(out).writeAsStringSync('${_encode(result)}\n');
  }
  Map<String, Object?>? read(String? path) => path == null
      ? null
      : jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
  final before = read(base), release = read(option('release'));
  _report(_table(before, result));
  if (before == null) return;
  final (:failures, :moves) = _judge(before, result, release);
  if (failures.isEmpty) return;
  _report(
    '\n${failures.join('\n')}\n\n'
    'To accept this, say why in a file of its own, '
    '$_accepted/<name of the change>.json:'
    '\n\n```json\n${_encode({'why': '<the reason>', ...moves})}\n```',
  );
  exitCode = 1;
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

Map<String, _Values> _measure(Directory checkout) {
  Directory(_directory).createSync(recursive: true);
  final bytes = <String, int>{}, instructions = <String, int>{};
  final allocated = <String, int>{}, collecting = <String, int>{};
  final time = <String, int>{}, memory = <String, int>{};

  const dartc = '$_directory/dartc';
  String cost(String name, List<String> command, {String? directory}) {
    final (milliseconds, kibibytes, output) = _timed(command, directory);
    time[name] = milliseconds;
    memory[name] = kibibytes;
    return output;
  }

  final built = cost('dartc', [
    Platform.resolvedExecutable,
    'tool/build.dart',
    '--checkout=.',
    File(dartc).absolute.path,
  ], directory: checkout.path);
  bytes['dartc'] = File(dartc).lengthSync();

  const named = '$_directory/dartc-symbols';
  _buildNamed(checkout, built, dartc, named);
  final heap = _heapFunctions(named);

  final programs = [
    for (final name in ['hello', 'medium'])
      (
        name: name,
        uri: Uri.file('bench/gate/$name.dart'),
        arguments: <String>[],
      ),
    ...benchPrograms(Uri.directory('bench/programs')),
  ];
  for (final program in programs) {
    final output = '$_directory/${program.name}';
    _run([dartc, program.uri.toFilePath(), '-o', output]);
    bytes[program.name] = File(output).lengthSync();
    instructions['run ${program.name}'] = _count([output, ...program.arguments])
        .own;
  }
<<<<<<< HEAD
  for (final name in ['hello', 'medium', 'second']) {
    final command = [named, 'bench/gate/$name.dart', '-o', '$_directory/$name'];
    final (:own, :heaps) = _count(command, without: heap);
    instructions['build $name'] = own;
    collecting['build $name'] = heaps;
    if (name != 'second') {
      allocated['build $name'] = _allocated(command, named);
=======
  for (final name in ['hello', 'medium']) {
    final cache = Directory('$_directory/cache');
    if (cache.existsSync()) cache.deleteSync(recursive: true);
    // The first build fills the cache that the second one reads.
    for (final build in ['build $name', 'build $name again']) {
      final count = _count([
        dartc,
        'bench/gate/$name.dart',
        '-o',
        '$_directory/$name',
      ], cache: cache);
      instructions[build] = (count / _grain).round() * _grain;
>>>>>>> 4a4a5e1e (perf: keep what the analyzer links of the dart: libraries in a cache of the user)
    }
  }

  // A large program, whose build is timed. It has the packages of this
  // checkout only from a file inside it.
  final style = Isolate.resolvePackageUriSync(
    Uri.parse('package:dart_style/dart_style.dart'),
  )!;
  const source = '$_directory/dart_style.dart',
      large = '$_directory/dart_style';
  File.fromUri(style.resolve('../bin/format.dart')).copySync(source);
  cost('dart_style', [File(dartc).absolute.path, source, '-o', large]);
  bytes['dart_style'] = File(large).lengthSync();
  return {
    'bytes': bytes,
    'instructions': instructions,
    'allocated': allocated,
    'collector instructions': collecting,
    'milliseconds': time,
    'peak KiB': memory,
  };
}

/// Builds to [named] the compiler at [compiler] again, with the names of its
/// functions, which tell where a build spends its instructions. Its build
/// [said] which entry it compiled.
void _buildNamed(
  Directory checkout,
  String said,
  String compiler,
  String named,
) {
  final entry = RegExp(
    r'^Compiler entry (.+)$',
    multiLine: true,
  ).firstMatch(said)![1]!;
  _run([
    File(compiler).absolute.path,
    entry,
    '--symbols',
    '-o',
    File(named).absolute.path,
  ], directory: checkout.path);
}

ProcessResult _run(
  List<String> command, {
  String? directory,
  Map<String, String>? environment,
}) {
  final result = Process.runSync(
    command.first,
    command.sublist(1),
    workingDirectory: directory,
    environment: environment,
    includeParentEnvironment: environment == null,
  );
  if (result.exitCode != 0) {
    stderr.writeln(
      'Failed with ${result.exitCode}: ${command.join(' ')}\n'
      '${result.stdout}${result.stderr}',
    );
    exit(1);
  }
  return result;
}

<<<<<<< HEAD
/// The instructions that [command] executes in an empty environment: those of
/// the functions in the ranges [without] apart from the rest.
({int own, int heaps}) _count(
  List<String> command, {
  List<(int, int)> without = const [],
}) {
=======
/// The instructions that [command] executes, in an environment that names only
/// the [cache] of dartc.
int _count(List<String> command, {Directory? cache}) {
>>>>>>> 4a4a5e1e (perf: keep what the analyzer links of the dart: libraries in a cache of the user)
  const profile = '$_directory/callgrind.out';
  _run(
    [
      '/usr/bin/valgrind',
      '--tool=callgrind',
      '--callgrind-out-file=$profile',
      ...command,
    ],
    environment: {'LC_ALL': 'C', 'DARTC_CACHE': cache?.path ?? ''},
  );
  final summary = File(profile)
      .readAsLinesSync()
      .lastWhere((line) => line.startsWith('summary:'));
  final count = int.parse(summary.substring('summary:'.length).trim());
  if (without.isEmpty) return (own: count, heaps: 0);
  // One line for each function, which callgrind knows by its address.
  final annotated = _run(['callgrind_annotate', '--threshold=100', profile]);
  final line = RegExp(r'^ *([\d,]+) .*\?\?\?:0x([0-9a-f]+) ', multiLine: true);
  var left = 0;
  for (final match in line.allMatches(annotated.stdout as String)) {
    final address = int.parse(match[2]!, radix: 16);
    if (without.any((r) => address >= r.$1 && address < r.$2)) {
      left += int.parse(match[1]!.replaceAll(',', ''));
    }
  }
  if (left == 0) {
    stderr.writeln('No instructions of the heap were found in $command.');
    exit(1);
  }
  return (own: count - left, heaps: left);
}

/// The bytes that [command] allocates, which [executable] with names runs.
/// How often it collects does not move them by more than the unused ends of
/// what is handed out at once.
int _allocated(List<String> command, String executable) {
  final symbols = _symbols(executable);
  final i = symbols.indexWhere((s) => s.name == 'dartc:runtime.collect');
  final collect = symbols[i].address;
  // The first address it takes relative to the instruction is that of the state.
  final code =
      _run([
            'objdump',
            '-d',
            '--no-show-raw-insn',
            '--start-address=$collect',
            '--stop-address=${symbols[i + 1].address}',
            executable,
          ]).stdout
          as String;
  final state = RegExp(r'\blea\b.*\(%rip\).*# ([0-9a-f]+)').firstMatch(code)!;
  const script = '$_directory/allocations.py';
  File(script).writeAsStringSync(_allocations);
  final result = Process.runSync(
    'gdb',
    ['-q', '-batch', '-nx', '-x', script, '--args', ...command],
    environment: {
      'COLLECT': '$collect',
      'SPENT': '${int.parse(state[1]!, radix: 16) + _spent}',
    },
  );
  final total = RegExp(
    r'^allocated (\d+)$',
    multiLine: true,
  ).firstMatch(result.stdout as String);
  if (total == null) {
    stderr.writeln('gdb failed on $command:\n${result.stdout}${result.stderr}');
    exit(1);
  }
  return int.parse(total[1]!);
}

/// The functions of [executable] in the order of their addresses.
List<({int address, String name})> _symbols(String executable) => [
  for (final line in (_run(['nm', '-n', executable]).stdout as String).split(
    '\n',
  ))
    if (line.split(' ') case [final address, 't' || 'T', ...final name])
      (address: int.parse(address, radix: 16), name: name.join(' ')),
];

/// Where the functions of [_ofHeap] are in [executable].
List<(int, int)> _heapFunctions(String executable) {
  final symbols = _symbols(executable);
  return [
    for (var i = 0; i + 1 < symbols.length; i++)
      if (_ofHeap.any((n) => symbols[i].name == 'dartc:runtime.$n'))
        (symbols[i].address, symbols[i + 1].address),
  ];
}

/// How long [command] takes, the peak of its memory and what it says.
(int, int, String) _timed(List<String> command, String? directory) {
  final report = File('$_directory/time').absolute.path;
  final result = _run([
    '/usr/bin/time',
    '-f',
    '%e %M',
    '-o',
    report,
    ...command,
  ], directory: directory);
  final [seconds, kibibytes] = File(report)
      .readAsStringSync()
      .trim()
      .split(' ');
  return (
    (double.parse(seconds) * 1000).round(),
    int.parse(kibibytes),
    result.stdout as String,
  );
}

_Values _values(Object? results, String kind) => {
  if (results case final Map<String, Object?> results)
    if (results[kind] case final Map<String, Object?> values)
      for (final MapEntry(:key, :value) in values.entries) key: value as int,
};

String _table(Map<String, Object?>? before, Map<String, Object?> after) {
  final rows = [
    '| Measure | Of | Before | After | Change |',
    '| --- | --- | ---: | ---: | ---: |',
  ];
  for (final kind in [
    'bytes',
    'instructions',
    'allocated',
    'collector instructions',
    'milliseconds',
    'peak KiB',
  ]) {
    final old = _values(before, kind);
    for (final MapEntry(:key, :value) in _values(after, kind).entries) {
      final was = old[key];
      final change = was == null
          ? ''
          : '${value > was ? '+' : ''}'
                '${((value - was) * 100 / was).toStringAsFixed(3)}%';
      rows.add('| $kind | $key | ${was ?? ''} | $value | $change |');
    }
  }
  return rows.join('\n');
}

/// What the files of [after] that [since] does not have, or has otherwise,
/// allow [name] of [kind] to grow.
int _allowed(
  Map<String, Object?> since,
  Map<String, Object?> after,
  String kind,
  String name,
) {
  final former = since['accepted'] as Map<String, Object?>? ?? const {};
  var sum = 0;
  for (final MapEntry(:key, :value)
      in (after['accepted'] as Map<String, Object?>).entries) {
    if (jsonEncode(value) != jsonEncode(former[key])) {
      sum += _values(value, kind)[name] ?? 0;
    }
  }
  return sum;
}

/// Why [after] may not follow [before], and what a file of [_accepted] would
/// have to say. Only a file that the commit adds or changes allows anything to
/// it. Since [release], every file added or changed counts.
({List<String> failures, Map<String, Map<String, int>> moves}) _judge(
  Map<String, Object?> before,
  Map<String, Object?> after,
  Map<String, Object?>? release,
) {
  final failures = <String>[];
  final moves = <String, Map<String, int>>{};
  for (final kind in ['bytes', 'instructions', 'allocated']) {
    final now = _values(after, kind), old = _values(before, kind);
    final released = _values(release, kind);
    for (final name in old.keys.where((name) => !now.containsKey(name))) {
      failures.add('- $kind of $name: no longer measured.');
    }
    for (final MapEntry(key: name, value: value) in now.entries) {
      final was = old[name];
      if (was == null) continue;
      final own = _allowed(before, after, kind, name);
      // The count of a build moves by up to the tolerance with its input
      // alone, so a second input has to see the rise in that of medium too.
      bool confirmed(_Values than) {
        if (kind != 'instructions') return true;
        if (name == 'build second') return false;
        final first = than['build second'];
        return name != 'build medium' ||
            first == null ||
            now['build second']! > first * (1 + _tolerance);
      }

      var needed = 0;
      void refuse(int than, int allowed, String what) {
        failures.add(
          '- $kind of $name: $value, ${value - than} more than $what $than'
          '${allowed > 0 ? ', of which $allowed is accepted' : ''}.',
        );
      }

      var rise = kind != 'bytes' && name.startsWith('build ')
          ? (was * _tolerance).floor()
          : 0;
      // The count of a build that was accepted is as free to move as any.
      if (value > was + rise &&
          !(own > 0 && value <= was + own + rise) &&
          confirmed(old)) {
        refuse(was, own, 'the commit it joins, at');
        needed = value - was;
      }
      // Rises that each pass add up. A value that this commit did not raise is
      // not its to answer for.
      final since = released[name];
      if (since != null && value > was) {
        final all = _allowed(release!, after, kind, name);
        final margin = kind == 'bytes' ? 0 : (since * _tolerance).floor();
        if (value > since + all + margin && confirmed(released)) {
          refuse(since, all, 'the release, at');
          final short = value - since - (all - own);
          if (short > needed) needed = short;
        }
      }
      if (needed > 0) (moves[kind] ??= {})[name] = needed;
    }
  }
  return (failures: failures, moves: moves);
}
