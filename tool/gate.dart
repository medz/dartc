import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../bench/programs.dart';
import 'gate_rules.dart';
import 'patches.dart';

export 'gate_rules.dart' show judge;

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

/// The function of the runtime that finds the frame of a return address. It
/// reads its table from the start of a slice of the code, so how long that takes
/// moves with where the code around a call lies, whatever that code does. The
/// count of a program leaves it out, and holds it apart.
const _ofFrames = {'lookupFrame'};

/// Where valgrind puts a program that it does not know as a file, which is one
/// without data. The addresses that it tells then start there.
const _loaded = 0x108000;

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
  if (stalePatches(checkout) case final stale?) {
    stderr.writeln(stale);
    exit(1);
  }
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
  _report(tableOf(before, result));
  if (before == null) return;
  final (:failures, :moves) = judge(before, result, release);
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

Map<String, Values> _measure(Directory checkout) {
  Directory(_directory).createSync(recursive: true);
  final bytes = <String, int>{}, instructions = <String, int>{};
  final allocated = <String, int>{}, collecting = <String, int>{};
  final frames = <String, int>{};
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
  final entry = RegExp(
    r'^Compiler entry (.+)$',
    multiLine: true,
  ).firstMatch(built)![1]!;
  // A release from before the map has no size to hold this one to.
  final mapped = _map(checkout, entry);
  if (mapped != null) bytes['dartc'] = mapped.size - mapped.empty;

  const named = '$_directory/dartc-symbols';
  _buildNamed(checkout, entry, dartc, named);
  final heap = _functions(named, _ofHeap);

  _measurePrograms(dartc, bytes, instructions, frames);
  final cache = Directory('$_directory/cache');
  for (final name in ['hello', 'medium', 'second']) {
    final command = [named, 'bench/gate/$name.dart', '-o', '$_directory/$name'];
    if (cache.existsSync()) cache.deleteSync(recursive: true);
    // The first build fills the cache that the next one reads.
    for (final build in [
      'build $name',
      if (name != 'second') 'build $name again',
    ]) {
      final (:own, :apart) = _count(command, apart: heap, cache: cache);
      if (apart == 0) {
        stderr.writeln('No instructions of the heap were found in $command.');
        exit(1);
      }
      instructions[build] = own;
      collecting[build] = apart;
    }
    if (name != 'second') {
      allocated['build $name'] = _allocated(command, named);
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
    'file bytes': {'dartc': File(dartc).lengthSync()},
    emptyPlaces: {'dartc': ?mapped?.empty},
    'instructions': instructions,
    'frame lookups': frames,
    'allocated': allocated,
    'collector instructions': collecting,
    'milliseconds': time,
    'peak KiB': memory,
  };
}

/// The size of the compiler that the map of [checkout] builds from [entry],
/// and the empty places between its tables, or null when it has no such tool.
/// Both are of one file, so where its tables came to lie drops out of them,
/// even if another build of the same compiler lays them out otherwise.
({int size, int empty})? _map(Directory checkout, String entry) {
  if (!File('${checkout.path}/tool/map.dart').existsSync()) return null;
  final mapped = File('$_directory/dartc-mapped').absolute;
  final totals =
      _run([
            Platform.resolvedExecutable,
            '--enable-asserts',
            'tool/map.dart',
            entry,
            '-o',
            mapped.path,
          ], directory: checkout.path).stdout
          as String;
  final line = RegExp('^(\\d+)\t$emptyPlaces\$', multiLine: true);
  return (
    size: mapped.lengthSync(),
    empty: int.parse(line.firstMatch(totals)?[1] ?? '0'),
  );
}

/// Builds the programs with [dartc] and runs them. Puts the size of each into
/// [bytes], what it executes to find frames into [frames] and all else that it
/// executes into [instructions].
void _measurePrograms(
  String dartc,
  Values bytes,
  Values instructions,
  Values frames,
) {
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
    final symbols = '$output-symbols';
    _run([dartc, program.uri.toFilePath(), '--symbols', '-o', symbols]);
    final (:own, :apart) = _count([
      symbols,
      ...program.arguments,
    ], apart: _functions(symbols, _ofFrames));
    instructions['run ${program.name}'] = own;
    frames['run ${program.name}'] = apart;
  }
}

/// Builds to [named] the compiler at [compiler] again from its [entry], with
/// the names of its functions, which tell where a build spends its
/// instructions.
void _buildNamed(
  Directory checkout,
  String entry,
  String compiler,
  String named,
) {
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

/// The instructions that [command] executes, in an environment that names only
/// the [cache] of dartc: those of the functions in the ranges [apart] and those
/// of the rest.
({int own, int apart}) _count(
  List<String> command, {
  required List<(int, int)> apart,
  Directory? cache,
}) {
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
  if (apart.isEmpty) return (own: count, apart: 0);
  // One line for each function, which callgrind knows by its address, with the
  // file that this counts from.
  final annotated = _run(['callgrind_annotate', '--threshold=100', profile]);
  final line = RegExp(
    r"^ *([\d,]+) .*\?\?\?:0x([0-9a-f]+)(?:'\d+)? \[(.+)\]$",
    multiLine: true,
  );
  var found = 0;
  for (final match in line.allMatches(annotated.stdout as String)) {
    final start = match[3] == '???' ? _loaded : 0;
    final address = int.parse(match[2]!, radix: 16) - start;
    if (address < 0) {
      stderr.writeln('Valgrind does not load $command at $_loaded.');
      exit(1);
    }
    if (apart.any((r) => address >= r.$1 && address < r.$2)) {
      found += int.parse(match[1]!.replaceAll(',', ''));
    }
  }
  return (own: count - found, apart: found);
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

/// Where the functions of the runtime with [names] are in [executable].
List<(int, int)> _functions(String executable, Set<String> names) {
  final symbols = _symbols(executable);
  return [
    for (var i = 0; i + 1 < symbols.length; i++)
      if (names.any((n) => symbols[i].name == 'dartc:runtime.$n'))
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
