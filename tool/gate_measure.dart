/// What tool/gate.dart measures of a checkout: how it builds, counts and reads
/// what it measures.
library;

import 'dart:io';
import 'dart:isolate';

import '../bench/programs.dart';
import 'count.dart';
import 'gate_rules.dart';

/// The functions of the runtime that collect and refill the heap, or move what
/// lives. When they run follows from the sizes of what was allocated before, so
/// a small change of a program or of its input moves their count by several
/// percent. The count of a build leaves them out and shows theirs apart. What
/// the build allocates, which they follow from, is held instead.
const _ofHeap = {
  'armNooks',
  'claimTrace',
  'collect',
  'countCollections',
  'exchangeGrants',
  'gatherSpans',
  'keepGaps',
  'keepNooks',
  'keepSpan',
  'lockTrace',
  'markAll',
  'move',
  'refill',
  'refillOld',
  'remember',
  'renew',
  'settle',
  'shareTrace',
  'traceOwn',
  'traceShare',
  'walkSpans',
};

/// The function of the runtime that finds the frame of a return address. It
/// reads its table from the start of a slice of the code, so how long that takes
/// moves with where the code around a call lies, whatever that code does. The
/// count of a program leaves it out, and holds it apart.
const _ofFrames = {'lookupFrame'};

/// Where the gate builds. The path is an argument of what it measures, so it
/// is the same for every commit.
const _directory = 'build/gate';

/// Where the state of the heap in what [checkout] builds holds each piece of
/// memory that it hands out objects from: the cursor, the limit and the bytes
/// that were handed out at once. With a nursery there are two, one of which is
/// put aside.
List<List<int>> _grantsIn(Directory checkout) {
  final source = '${checkout.path}/pub/dartc_runtime/lib/src';
  // Older commits have all of these in heap.dart.
  String text(String file) => switch (File('$source/$file')) {
    final file when file.existsSync() => file.readAsStringSync(),
    _ => '',
  };
  int place(String text, String name) =>
      int.parse(RegExp('\\b$name = (\\d+)').firstMatch(text)![1]!);
  final words = text('heap_words.dart') + text('heap.dart');
  final grant = [
    for (final name in ['Cursor', 'Limit', 'Spent'])
      place(words, '(?:heap$name|_${name.toLowerCase()})'),
  ];
  if (!File('$source/nursery.dart').existsSync()) return [grant];
  // Up to 0.9.5 only what comes before this has a number.
  final start = words.contains('heapAside =')
      ? place(words, 'heapAside')
      : place(text('lifetime.dart'), '_externalLimit') + 8;
  final aside = start - grant.first;
  return [
    grant,
    [for (final field in grant) field + aside],
  ];
}

/// Where the script of [_allocations] is written.
const _script = '$_directory/allocations.py';

/// Run by gdb on a program of dartc with names, this prints what it allocated:
/// what each collection finds used, less what the one before it left so. After
/// a collection the memory for old objects can go on where it was, and what
/// moved there is not new.
const _allocations = r'''
import gdb, os

collect, done = (int(os.environ[n]) for n in ('COLLECT', 'DONE'))
grants = [[int(f) for f in g.split(',')] for g in os.environ['GRANTS'].split()]
register = os.environ['REGISTER']
gdb.execute('set startup-with-shell off')
gdb.execute('unset environment')
gdb.execute('starti')
with open('/proc/%d/maps' % gdb.selected_inferior().pid) as maps:
    # The kernel may map its own pages below those of a program.
    base = next(int(l.split('-')[0], 16) for l in maps
                if l.rstrip().endswith('/dartc'))
total = 0
former = {}

def heap():
    # With isolates, a register leads to what is the own of each.
    return int(gdb.parse_and_eval('$' + register)) if register else base

def word(address):
    data = gdb.selected_inferior().read_memory(address, 8)
    return int.from_bytes(bytes(data), 'little', signed=True)

def used(start):
    return sum(word(start + spent) - word(start + limit) + word(start + cursor)
               for cursor, limit, spent in grants)

def add(start):
    global total
    total += used(start) - former.get(start, 0)

class Collect(gdb.Breakpoint):
    first = None

    def stop(self):
        # The first call makes the heap of the first isolate, which ends the
        # program.
        start = heap()
        self.first = self.first or start
        add(start)
        return False

class Done(gdb.Breakpoint):
    def stop(self):
        start = heap()
        former[start] = used(start)
        return False

collections = Collect('*%d' % (base + collect), internal=True)
Done('*%d' % (base + done), internal=True)
gdb.execute('catch syscall exit_group')
gdb.execute('continue')
add(collections.first)
print('allocated', total)
''';

/// What the gate measures of the compiler of [checkout] with the programs of
/// this one. [large] counts the builds of two large programs too.
Future<Map<String, Values>> measure(
  Directory checkout,
  Counter counter, {
  required bool large,
}) => _Measurement(checkout, counter).run(large: large);

/// Runs [command] and tells what it says, or ends the gate if it fails.
Future<String> output(List<String> command, {String? directory}) async {
  final result = await Process.run(
    command.first,
    command.sublist(1),
    workingDirectory: directory,
  );
  if (result.exitCode != 0) {
    stderr.writeln(
      'Failed with ${result.exitCode}: ${command.join(' ')}\n'
      '${result.stdout}${result.stderr}',
    );
    exit(1);
  }
  return result.stdout as String;
}

/// The compiler that is measured. It holds the names of its functions, which
/// tell where a build spends its instructions, so one build of it serves every
/// measure.
const _dartc = '$_directory/dartc';

/// The parts of the compiler's file that its names have, or move by their
/// alignment.
const _unnamed = [
  '.strtab',
  '.symtab',
  '.shstrtab',
  'section headers',
  'padding',
];

/// One large program, whose build is timed. It has the packages of this
/// checkout only from a file inside it.
const _source = '$_directory/dart_style.dart',
    _formatter = '$_directory/dart_style';

final class _Measurement(final Directory checkout, final Counter counter) {
  final Values bytes = {}, instructions = {}, allocated = {};
  final Values collecting = {}, frames = {}, largeCounts = {};
  final Values time = {}, memory = {};
  final Values fileBytes = {}, places = {};

  Future<Map<String, Values>> run({required bool large}) async {
    Directory(_directory).createSync(recursive: true);
    final entry = await _entry();
    // The map of the large program needs no built compiler, so it runs while
    // the compiler builds, which takes longer.
    await (_buildCompiler(entry), _mapLarge()).wait;
    fileBytes['dartc'] = File(_dartc).lengthSync();
    final heap = await _functions(_dartc, _ofHeap);
    for (final name in _built) {
      final cache = Directory('$_directory/cache-$name');
      if (cache.existsSync()) cache.deleteSync(recursive: true);
    }
    File(_script).writeAsStringSync(_allocations);
    // Counts do not move with what else runs, so all of them run side by side.
    await _sideBySide([
      _buildLargeTwice,
      for (final program in _programs()) () => _measureProgram(program),
      for (final name in _built) () => _measureBuild(name, heap),
    ]);
    if (large) {
      await _sideBySide([
        () => _measureLarge('dartc', '${checkout.path}/$entry'),
        () => _measureLarge('dart_style', _source),
      ]);
    }

    return {
      'bytes': bytes,
      'file bytes': fileBytes,
      emptyPlaces: places,
      'instructions': instructions,
      'frame lookups': frames,
      'allocated': allocated,
      'collector instructions': collecting,
      'large instructions': largeCounts,
      'milliseconds': time,
      'peak KiB': memory,
    };
  }

  /// Writes the entry of the compiler, with a compiler that does nothing, so
  /// that the VM compiles it only once.
  Future<String> _entry() async {
    final probe = File('$_directory/probe')..writeAsStringSync('');
    final said = await output([
      Platform.resolvedExecutable,
      'tool/build.dart',
      '--with=/bin/true',
      '--checkout=.',
      probe.absolute.path,
    ], directory: checkout.path);
    final line = RegExp(r'^Compiler entry (.+)$', multiLine: true);
    return line.firstMatch(said)![1]!;
  }

  /// Builds the compiler from [entry] with the VM and keeps what that costs.
  /// Where the checkout has a tool to map it, the same build tells its size.
  Future<void> _buildCompiler(String entry) async {
    final arguments = [
      entry,
      // As tool/build.dart does.
      '-Dtls.compact=true',
      '--symbols',
      '-o',
      File(_dartc).absolute.path,
    ];
    final totals = await _timed('dartc', [
      Platform.resolvedExecutable,
      if (_mapped) ...[
        '--enable-asserts',
        'tool/map.dart',
      ] else ...[
        'pub/dartc_command/bin/dartc.dart',
        'build',
      ],
      ...arguments,
    ], directory: checkout.path);
    if (_mapped) _keepSize('dartc', File(_dartc), totals, _unnamed);
  }

  /// Tells what the large program holds, with the compiler of the checkout
  /// under the VM, which links the same file as the built one.
  Future<void> _mapLarge() async {
    final style = Isolate.resolvePackageUriSync(
      Uri.parse('package:dart_style/dart_style.dart'),
    )!;
    File.fromUri(style.resolve('../bin/format.dart')).copySync(_source);
    if (!_mapped) return;
    final mapped = File('$_directory/dart_style-mapped').absolute;
    final totals = await output([
      Platform.resolvedExecutable,
      '--enable-asserts',
      'tool/map.dart',
      File(_source).absolute.path,
      '-o',
      mapped.path,
    ], directory: checkout.path);
    _keepSize('dart_style', mapped, totals, const []);
  }

  bool get _mapped => File('${checkout.path}/tool/map.dart').existsSync();

  /// Keeps the size of [file], which [totals] maps, without the empty places
  /// between its tables, whose room moves with the numbers that classes get,
  /// and without its parts [besides].
  void _keepSize(String name, File file, String totals, List<String> besides) {
    int of(String owner) {
      final line = RegExp(
        '^(\\d+)\t${RegExp.escape(owner)}\$',
        multiLine: true,
      );
      return int.parse(line.firstMatch(totals)?[1] ?? '0');
    }

    places[name] = of(emptyPlaces);
    bytes[name] = besides.fold(
      file.lengthSync() - places[name]!,
      (size, part) => size - of('file: $part'),
    );
  }

  Future<void> _buildLarge() async {
    await _timed('dart_style', [
      File(_dartc).absolute.path,
      'build',
      _source,
      '-o',
      _formatter,
    ]);
    fileBytes['dart_style'] = File(_formatter).lengthSync();
  }

  /// Fails unless one processor gives the large program byte for byte as all
  /// of them do, which share its code among isolates.
  Future<void> _buildLargeTwice() async {
    await _buildLarge();
    const alone = '$_formatter-alone';
    await output([
      ...['taskset', '--cpu-list', '${permittedProcessors().first}'],
      ...[File(_dartc).absolute.path, 'build', _source, '-o', alone],
    ]);
    await output(['cmp', _formatter, alone]);
  }

  /// Runs [command], keeps how long it takes and the peak of its memory, and
  /// tells what it says.
  Future<String> _timed(
    String name,
    List<String> command, {
    String? directory,
  }) async {
    final report = File('$_directory/time-$name').absolute.path;
    final said = await output([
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
    time[name] = (double.parse(seconds) * 1000).round();
    memory[name] = int.parse(kibibytes);
    return said;
  }

  /// The instructions that [command] executes, with only the [cache] of dartc
  /// in its environment: those of the functions in the ranges [apart] and
  /// those of the rest.
  Future<({int own, int apart})> _count(
    String name,
    List<String> command, {
    List<(int, int)> apart = const [],
    String cache = '',
  }) async {
    final blocks = await counter.count(
      command,
      '$_directory/$name.counts',
      environment: {'LC_ALL': 'C', 'DARTC_CACHE': cache},
    );
    var own = 0, found = 0;
    for (final (offset, count) in blocks) {
      apart.any((r) => offset >= r.$1 && offset < r.$2)
          ? found += count
          : own += count;
    }
    return (own: own, apart: found);
  }

  /// Builds [program], runs it and keeps its size and counts.
  Future<void> _measureProgram(
    ({String name, Uri uri, List<String> arguments}) program,
  ) async {
    final (:name, :uri, :arguments) = program;
    final built = '$_directory/$name', symbols = '$built-symbols';
    final dartc = File(_dartc).absolute.path, source = uri.toFilePath();
    await output([dartc, 'build', source, '-o', built]);
    bytes[name] = File(built).lengthSync();
    await output([dartc, 'build', source, '--symbols', '-o', symbols]);
    final (:own, :apart) = await _count(name, [
      symbols,
      ...arguments,
    ], apart: await _functions(symbols, _ofFrames));
    instructions['run $name'] = own;
    frames['run $name'] = apart;
  }

  /// Counts the builds of the input [name] and what they allocate.
  Future<void> _measureBuild(String name, List<(int, int)> heap) async {
    final command = [
      _dartc,
      'build',
      'bench/gate/$name.dart',
      '-o',
      '$_directory/$name-built',
    ];
    // The first build fills the cache that the next one reads.
    for (final (i, build) in [
      'build $name',
      if (name != 'second') 'build $name again',
    ].indexed) {
      final (:own, :apart) = await _count(
        '$name-build-$i',
        command,
        apart: heap,
        cache: '$_directory/cache-$name',
      );
      if (apart == 0) {
        stderr.writeln('No instructions of the heap were found in $command.');
        exit(1);
      }
      instructions[build] = own;
      collecting[build] = apart;
    }
    if (name != 'second') {
      allocated['build $name'] = await _allocated(
        command,
        _dartc,
        _grantsIn(checkout),
      );
    }
  }

  /// Counts the build of [input], a large program.
  Future<void> _measureLarge(String name, String input) async {
    final (:own, :apart) = await _count('large-$name', [
      File(_dartc).absolute.path,
      'build',
      File(input).absolute.path,
      '-o',
      File('$_directory/large-$name').absolute.path,
    ]);
    largeCounts['build $name'] = own + apart;
  }
}

/// The inputs whose builds are counted.
const _built = ['hello', 'medium', 'second'];

/// The programs that are built and run.
List<({String name, Uri uri, List<String> arguments})> _programs() => [
  for (final name in ['hello', 'medium'])
    (name: name, uri: Uri.file('bench/gate/$name.dart'), arguments: <String>[]),
  ...benchPrograms(Uri.directory('bench/programs')),
];

/// Runs [tasks], as many at a time as the host has processors.
Future<void> _sideBySide(List<Future<void> Function()> tasks) async {
  final next = tasks.iterator;
  Future<void> work() async {
    while (next.moveNext()) {
      await next.current();
    }
  }

  await [for (var i = 0; i < Platform.numberOfProcessors; i++) work()].wait;
}

/// The bytes that [command] allocates, which [executable] with names runs.
/// How often it collects moves them only by the ends that stay unused where
/// the next object did not fit.
Future<int> _allocated(
  List<String> command,
  String executable,
  List<List<int>> grants,
) async {
  final symbols = await _symbols(executable);
  final i = symbols.indexWhere((s) => s.name == 'dartc:runtime.collect');
  final collect = symbols[i].address;
  // The first address it takes is that of the state, relative to the instruction
  // or to where the isolate has what is its own.
  final code = await output([
    'objdump',
    '-d',
    '--no-show-raw-insn',
    '--start-address=$collect',
    '--stop-address=${symbols[i + 1].address}',
    executable,
  ]);
  final state = RegExp(
    r'\blea\b.*\(%rip\).*# ([0-9a-f]+)|\blea +0x([0-9a-f]+)\(%(r15)\)',
  ).firstMatch(code)!;
  final place = int.parse(state[1] ?? state[2]!, radix: 16);
  // It returns in one place.
  final done = RegExp(
    r'^ *([0-9a-f]+):\s+ret',
    multiLine: true,
  ).allMatches(code).single;
  final result = await Process.run(
    'gdb',
    ['-q', '-batch', '-nx', '-x', _script, '--args', ...command],
    environment: {
      'COLLECT': '$collect',
      'DONE': '${int.parse(done[1]!, radix: 16)}',
      'GRANTS': [
        for (final grant in grants)
          [for (final field in grant) place + field].join(','),
      ].join(' '),
      'REGISTER': state[3] ?? '',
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
Future<List<({int address, String name})>> _symbols(String executable) async =>
    [
      for (final line in (await output(['nm', '-n', executable])).split('\n'))
        if (line.split(' ') case [final address, 't' || 'T', ...final name])
          (address: int.parse(address, radix: 16), name: name.join(' ')),
    ];

/// Where the functions of the runtime with [names] are in [executable].
Future<List<(int, int)>> _functions(
  String executable,
  Set<String> names,
) async {
  final symbols = await _symbols(executable);
  return [
    for (var i = 0; i + 1 < symbols.length; i++)
      if (names.any((n) => symbols[i].name == 'dartc:runtime.$n'))
        (symbols[i].address, symbols[i + 1].address),
  ];
}
