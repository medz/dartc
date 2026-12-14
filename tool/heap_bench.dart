/// Time the shared heap with the two compilers built on this host.
/// Run `dart run tool/heap_bench.dart <base> <old-dartc> <dartc>`.
library;

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dartc/compiler_api.dart' show Parallelism;
import 'package:dartc_compiler/driver.dart';

import '../bench/answers.dart';
import '../bench/compare.dart';
import '../bench/parallel.dart' show buildProbe, observeBatch;
import '../bench/run.dart' show BenchmarkProgram, benchmarkPrograms;

const _strict = ['--only-ssa', '--report-backend'];
const _nativeRounds = {
  'many': 2000000,
  'crossing': 20000,
  'short': 40000,
  'mixed': 40000,
  'kept': 300,
};
final _host = hostTarget!.label.replaceAll('_', '-');

Future<void> main(List<String> args) async {
  final references = args.lastOrNull == '--references';
  final [base, previous, compiler] = references
      ? args.sublist(0, args.length - 1)
      : args;
  requireCommittedSources(Directory.current.path);
  final scratch = Directory('.dart_tool').absolute.createTempSync('heap-');
  try {
    print('Dart SDK ${Platform.version}');
    print(_run('uname', ['-a']).trim());
    print(_run('clang', ['--version']).split('\n').first);
    print(
      Platform.isMacOS
          ? _run('sysctl', ['-n', 'machdep.cpu.brand_string']).trim()
          : _run('lscpu', []).trim(),
    );
    _image(previous);
    _image(compiler);
    final timer = '${scratch.path}/clock';
    final clock = referenceSources('bench/heap_calls.md', scratch)('clock.c');
    _run('clang', ['-O2', '-g0', clock, '-o', timer]);
    print('Native clock from fork to wait4, including startup and exit.');
    final suite = _Comparison(
      base,
      previous,
      compiler,
      scratch,
      timer,
      references,
    );
    if (!references) await suite.boundary();
    for (final program in _programs(scratch)) {
      if (!references || _nativeRounds.containsKey(program.name)) {
        await suite.compare(program);
      }
    }
  } finally {
    scratch.deleteSync(recursive: true);
  }
}

List<BenchmarkProgram> _programs(Directory dir) {
  final lists = referenceSources('bench/lists.md', dir);
  final many = File('${dir.path}/many.dart')
    ..writeAsStringSync(
      File('test/crossing/objects.dart')
          .readAsStringSync()
          .replaceFirst('i < 20000;', 'i < 2000000;'),
    );
  return [
    (name: 'short', entry: File(lists('program.dart')), args: []),
    (name: 'kept', entry: File('bench/programs/kept.dart'), args: []),
    (name: 'mixed', entry: File('test/crossing/publish.dart'), args: []),
    (name: 'many', entry: many, args: []),
    (name: 'scalar', entry: File('test/parallel/pair.dart'), args: ['a', 'b']),
    (name: 'crossing', entry: File('test/crossing/objects.dart'), args: []),
    for (final n in ['objects', 'wide', 'links'])
      (name: n, entry: File('test/collection/$n.dart'), args: []),
    ...benchmarkPrograms(
      Directory('bench').absolute.uri,
      dir,
    ).where((p) => p.name != 'kept'),
  ];
}

ExpectedOutput _answer(BenchmarkProgram p) {
  int squares(int n) => n * (n + 1) * (2 * n + 1) ~/ 6;
  int wide(int n) => 4 * triangular(n) + 99 * n;
  return switch (p.name) {
    'short' => .new('${40000 * triangular(1000)}\n'),
    'mixed' => .new('${40000 * (triangular(1001) + 1)}\n'),
    'crossing' => .new('${_objects(20000)}\n'),
    'many' => .new('${_objects(2000000)}\n'),
    'scalar' => .new('${squares(100) + squares(101)}\n'),
    'wide' => .new('${wide(300) + 8 * wide(500)}\n'),
    'links' => .new('0\n0\n${triangular(2049) + 7 * 2049}\n'),
    'objects' => .new('${_retained()}\n'),
    _ => benchAnswer(p.name, p.args),
  };
}

// One 100-node list per invocation including the base case. Each other
// list contributes its triangular sum. The two distinct holders dispatch
// to 1 and 2 and both retain a three-node chain.
int _retained() {
  var total =
      301 * triangular(100) +
      triangular(2000) +
      6 * triangular(4000) +
      12 +
      2 * triangular(3);
  for (var n = 1; n <= 300; n++) {
    total += triangular(50) + triangular(10) + 30;
    for (var d = 0; d <= 10; d++) {
      total += (n + d) * (n < 20 ? n + d : 2 + d);
    }
    total += n + triangular(3) + (n < 5 ? n * n : n);
    total += n < 100
        ? 7
        : n < 150
        ? 6
        : 10;
  }
  return total;
}

// Sum the scalar observations directly, without constructing a heap.
int _objects(int count) {
  var total = 0;
  for (var i = 0; i < count; i++) {
    final s = i % 40;
    final area = i.isEven ? 3 * (i % 50) : s * s;
    final other = 2 * (i % 60);
    total += area + (i.isEven ? 0 : s);
    total += (area > other ? area : other) + (area > 35 ? area : 35);
    total += (i % 100 == 0 ? -1 : i - 1) + (i % 3 == 0 ? 1 : 3);
    total += 2 * i + 1;
  }
  return total;
}

final class _Comparison(
  final String base,
  final String previous,
  final String compiler,
  final Directory scratch,
  final String timer,
  final bool references,
) {
  final _objectTimes = <String, Map<String, double>>{};

  String path(String file) => '${scratch.path}/$file';

  Future<void> boundary() async {
    for (final (name, answer) in [
      ('crossing/callback', '22\n'),
      ('collection/properties', '412341\n'),
      ('collection/events', '24\n'),
      ('collection/leases', '202\n'),
    ]) {
      final control = File('test/$name.dart').absolute.path;
      for (final strict in [false, true]) {
        final program = path('control-$strict');
        final report = _build(compiler, control, program, strict: strict);
        if (report != 'backend=ssa target=$_host' ||
            _run(program, []) != answer) {
          throw StateError('$name failed.');
        }
        print('$name strict=$strict $report');
      }
    }
    final probe = buildProbe(scratch);
    final owner = path('owner');
    _run('cc', [
      '-fPIC',
      '-pthread',
      if (Platform.isMacOS) '-dynamiclib' else '-shared',
      'test/crossing/ownership.c',
      '-o',
      owner,
    ]);
    for (final (name, expected, args) in [
      ('values', 'ok\n', ['parallel']),
      ('ownership', '906\nbalanced\n', [owner, 'parallel']),
      ('events', '120000012\n', ['parallel']),
      ('leases', '120000190\n', ['parallel']),
      ('observations', 'observed\n', <String>[]),
      ('heap', '16809984\n', <String>[]),
    ]) {
      final closed = name == 'events' || name == 'leases';
      final directory = closed ? 'collection' : 'crossing';
      final entry = File('test/$directory/$name.dart');
      print('\n### $name worker ownership\n');
      final independent = closed || name == 'values' || name == 'ownership';
      var overlapped = false;
      for (final policy in ['0', 'auto', '1,none']) {
        final binary = path('$name-$policy');
        final source = entry.absolute.path;
        final report = _build(
          compiler,
          source,
          binary,
          policy: policy,
          strict: closed,
        );
        final backend = closed ? 'ssa' : 'mixed';
        if (report != 'backend=$backend target=$_host')
          throw StateError(report);
        await _contract(name, source, binary, policy: policy, backend: report);
        final overlap = observeBatch(
          binary,
          probe,
          '$name --parallel=$policy',
          args: args,
          expected: expected,
          serial: !independent || policy == '0',
        );
        if (overlap > 0) overlapped = true;
      }
      if (independent && !overlapped) {
        throw StateError('No measured native thread overlap in $name.');
      }
    }
  }

  Future<void> compare(BenchmarkProgram p) async {
    final BenchmarkProgram(:name, :entry, :args) = p;
    final source = entry.absolute.path;
    print('\n## $name\n');
    final before = path('before-$name'), after = path('dartc-$name');
    final oldReport = _build(previous, source, before);
    final report = _build(compiler, source, after);
    final expected = _answer(p);
    print('Required stdout SHA-256 `${expected.hash}`.');
    _checkStrict(previous, p, 'before-$name', oldReport, expected);
    final pure = report == 'backend=ssa target=$_host';
    if (const {
          'short',
          'kept',
          'lists',
          'objects',
          'wide',
          'links',
          'scalar',
        }.contains(name) &&
        !pure) {
      throw StateError('$name requires complete SSA ownership.');
    }
    final strict = _checkStrict(compiler, p, name, report, expected);
    await _contract(name, source, after, backend: report);
    final rounds =
        _nativeRounds[name] ??
        switch (name) {
          'lists' => 2000,
          'record_sum' || 'sum' => 4000000,
          'sieve' => 8,
          _ => 1,
        };
    print('\n| Program | File | Text | Time | Spread | Peak RSS | Gain |');
    print('| --- | ---: | ---: | ---: | ---: | ---: | --- |');
    compareExecutables(
      name,
      before,
      after,
      args,
      expected,
      scratch,
      nativeTimer: timer,
      work: rounds,
    );
    if (name == 'many' || name == 'crossing') {
      _objectTimes[name] = _native(name, after, expected.value, rounds);
      if (_objectTimes.length == 2) {
        _hot(
          'objects loop',
          _objectTimes['crossing']!,
          _objectTimes['many']!,
          2000000 - 20000,
        );
      }
    }
    if (!references) _sdk(name, entry, rounds, expected, args);
    if (name == 'short' || name == 'kept' || name == 'mixed') {
      await _work(name, entry, strict ?? after, expected.value);
    }
  }

  String? _checkStrict(
    String tool,
    BenchmarkProgram program,
    String name,
    String backend,
    ExpectedOutput expected,
  ) {
    final strict = path('strict-$name');
    final source = program.entry.absolute.path;
    if (backend == 'backend=ssa target=$_host') {
      _build(tool, source, strict, strict: true);
      if (!expected.accepts(_run(strict, program.args))) throw StateError(name);
      return strict;
    }
    final refused = Process.runSync(tool, [source, ..._strict, '-o', strict]);
    final message = refused.stderr as String;
    if (refused.exitCode == 0 || !message.contains('Not supported yet:')) {
      throw StateError('$name strict result: $message');
    }
    print('Strict refusal: ${message.split('\n').first}');
    return null;
  }

  Future<void> _work(
    String name,
    File source,
    String binary,
    String answer,
  ) async {
    final rounds = _nativeRounds[name]!;
    final mixed = name == 'mixed';
    final baseTimes = _native(name, binary, answer, rounds);
    const factor = 16;
    final count = rounds * factor;
    final batch = File(path('long-$name.dart'))
      ..writeAsStringSync(_repeat(source, rounds, count));
    final expected = '${factor * int.parse(answer.trim())}\n';
    print('\n### $count rounds\n');
    final longer = path('long-$name');
    final report = _build(compiler, batch.path, longer);
    if (_run(longer, const []) != expected) throw StateError(name);
    if (mixed) {
      if (report != 'backend=mixed target=$_host') throw StateError(report);
    } else {
      if (report != 'backend=ssa target=$_host') throw StateError(report);
      _build(compiler, batch.path, longer, strict: true);
    }
    await _contract(name, batch.path, longer, backend: report);
    final old = path('before-long-$name');
    final result = _build(previous, batch.path, old);
    final oracle = ExpectedOutput(expected);
    _checkStrict(
      previous,
      (entry: batch, name: name, args: []),
      'before-long-$name',
      result,
      oracle,
    );
    compareExecutables(
      'long-$name',
      old,
      longer,
      [],
      oracle,
      scratch,
      nativeTimer: timer,
      work: count,
    );
    final times = _native(
      name,
      longer,
      expected,
      count,
      rounds: (rounds, count),
    );
    if (!references) _sdk(name, batch, count, oracle, []);
    _hot(name, baseTimes, times, count - rounds);
  }

  void _hot(
    String name,
    Map<String, double> baseTimes,
    Map<String, double> times,
    int extra,
  ) {
    print('\nAdditional work per round in nanoseconds, excluding fixed costs');
    for (final MapEntry(:key, :value) in times.entries) {
      final nanos = (value - baseTimes[key]!) * 1000 / extra;
      print('- $key ${nanos.toStringAsFixed(1)}');
    }
  }

  void _sdk(
    String name,
    File source,
    int rounds,
    ExpectedOutput answer,
    List<String> arguments,
  ) {
    bool compare(File input) => compareSdk(
      compiler,
      input.absolute.path,
      timer,
      scratch,
      answer,
      name: '$name-$rounds-${input.uri.pathSegments.last}',
      arguments: arguments,
      rounds: rounds,
      options: name == 'short' || name == 'kept'
          ? _strict
          : ['--report-backend'],
    );
    if (compare(source) || name != 'short') return;
    // Keep the original result above. Both compilers get exactly the
    // same number of lists with fewer outstanding recursive calls.
    print('Supplemental SDK run in groups of 1000 lists.');
    final program = source.readAsStringSync().replaceFirst(
      'repeat($rounds, 1000)',
      'batches(${rounds ~/ 1000})',
    );
    final grouped = File(path('grouped.dart'))
      ..writeAsStringSync(
        '$program\nint batches(int n) => n == 0 ? 0 : repeat(1000, 1000) + batches(n - 1);\n',
      );
    compare(grouped);
  }

  Map<String, double> _native(
    String name,
    String binary,
    String expected,
    int work, {
    (int, int)? rounds,
  }) {
    final lists = name == 'short';
    final calls = name == 'many' || name == 'crossing';
    final note = lists
        ? 'lists'
        : calls
        ? 'heap_calls'
        : 'heap';
    final extract = referenceSources('bench/$note.md', scratch);
    if (!lists) extract(calls ? 'objects.h' : 'cells.h');
    final caller = extract('caller.c');
    if (name == 'crossing') {
      File(caller).writeAsStringSync(_repeat(File(caller), 2000000, 20000));
    }
    if (rounds case (final from, final to)) {
      File(caller).writeAsStringSync(_repeat(File(caller), from, to));
    }
    final arch = _host.split('-').last;
    final sources = {'c': extract('kernel.c'), 'assembly': extract('$arch.S')};
    for (final MapEntry(key: key, value: source) in sources.entries) {
      _run('clang', [
        '-O2',
        '-g0',
        '-fwrapv',
        if (name == 'mixed') '-DMIXED',
        caller,
        source,
        '-o',
        path(key),
      ]);
      _image(path(key));
    }
    final oracle = File(path('expected'))..writeAsStringSync(expected);
    return compareReferences(
      base,
      binary,
      path('c'),
      path('assembly'),
      oracle.path,
      work: work,
      options: calls || name == 'mixed' ? ['--report-backend'] : _strict,
      nativeTimer: timer,
    );
  }
}

String _repeat(File input, int from, int to) {
  final code = input.readAsStringSync();
  final count = RegExp(r'\b' + from.toString() + r'\b');
  final found = count.allMatches(code).single;
  return code.replaceRange(found.start, found.end, '$to');
}

/// Compare the CLI artifact with one built under the actual body and call
/// contract. Naming a function in a symbol table cannot establish a call.
Future<void> _contract(
  String name,
  String source,
  String executable, {
  String policy = '0',
  String? backend,
}) async {
  final library = Uri.file(source).toString();
  final bodies = switch (name) {
    'mixed' => {'install', 'build', 'sum'},
    'heap' => {'combine', 'first', 'update'},
    'values' => {'choose', 'outer', 'score'},
    'ownership' => {'next', 'across', 'respond'},
    'observations' => {'fresh', 'across'},
    'many' || 'crossing' => {'area', 'side', 'larger', 'second', 'link'},
    _ => <String>{},
  };
  final edges = switch (name) {
    'mixed' => [('install', 'publish')],
    'values' => [('outer', 'append')],
    'ownership' => [('across', 'register'), ('across', 'nativeCall')],
    'observations' => [('across', 'collectInCaller')],
    _ => <(String, String)>[],
  };
  final incoming = switch (name) {
    'mixed' => {'install', 'sum'},
    'values' => {'outer', 'choose'},
    _ => bodies,
  };
  late final Map<String, int> metadata;
  final built = await buildExecutable(
    source,
    await packagedSdk(hostTarget!),
    CompileOptions(
      target: hostTarget!,
      parallel: Parallelism.tryParse(policy)!,
    ),
    contract: SsaExecutableContract(
      allowsLegacy: backend != 'backend=ssa target=$_host',
      calledFromLegacy: {
        for (final fn in incoming) (library: library, name: fn),
      },
      onHeap: (state, layouts, maps) {
        metadata = {'state': state, 'layouts': layouts, 'stackMaps': maps};
      },
      requiredBodies: {for (final fn in bodies) (library: library, name: fn)},
      callsToLegacy: {
        for (final (from, to) in edges)
          ((library: library, name: from), (library: library, name: to)),
      },
    ),
  );
  final bytes = File(executable).readAsBytesSync();
  if ((bodies.isNotEmpty && built.backend != .mixed) ||
      (backend != null &&
          backend != 'backend=${built.backend.name} target=$_host') ||
      sha256.convert(bytes) != sha256.convert(built.bytes)) {
    throw StateError('CLI and contracted API output differ for $name.');
  }
  final id = File(executable).uri.pathSegments.last;
  if (name == 'scalar' && metadata.values.any((n) => n != 0)) {
    throw StateError('Unused heap in scalar command.');
  }
  recordMeasurement('metadata', id, {
    ...metadata,
    'sha256': sha256.convert(bytes).toString(),
    'bodies': bodies.toList(),
    'incoming': incoming.toList(),
    'outgoing': [
      for (final (from, to) in edges) [from, to],
    ],
    'policy': policy,
  });
  print('Heap metadata in bytes: $metadata.');
  print('Verified ${built.functions} bodies $bodies.');
  for (final (from, to) in edges) {
    print('SSA $from → $to in the existing compiler.');
  }
}

String _build(
  String compiler,
  String input,
  String output, {
  bool strict = false,
  String? policy,
}) {
  final report = _run(compiler, [
    input,
    if (policy != null) '--parallel=$policy',
    if (strict) ..._strict else '--report-backend',
    '-o',
    output,
  ]).trim();
  final backend = report.split('\n').first;
  if (!backend.endsWith(' target=$_host') ||
      strict && backend != 'backend=ssa target=$_host') {
    throw StateError(report);
  }
  print('${strict ? 'strict' : 'default'} $report');
  _image(output);
  return backend;
}

void _image(String file) {
  final type = _run('file', ['-b', file]).trim();
  final (format, isa) = switch (_host) {
    'macos-arm64' => ('Mach-O 64-bit', 'arm64'),
    'linux-arm64' => ('ELF 64-bit', 'aarch64'),
    'linux-x64' => ('ELF 64-bit', 'x86-64'),
    _ => throw UnsupportedError(_host),
  };
  if (!type.contains(format) || !type.contains(isa)) throw StateError(type);
  final report = _run('size', [Platform.isMacOS ? '-m' : '-A', file]);
  final sections = RegExp(
    Platform.isMacOS ? r'Section (__\w+): (\d+)' : r'^(\.\S+)\s+(\d+)',
    multiLine: true,
  ).allMatches(report).map((m) => '${m[1]}=${m[2]}').join(' ');
  print(
    '${File(file).uri.pathSegments.last} $format $isa ${File(file).lengthSync()} B $sections',
  );
}

String _run(String command, List<String> args) {
  final result = Process.runSync(command, args);
  if (result.exitCode != 0) {
    throw ProcessException(
      command,
      args,
      result.stderr as String,
      result.exitCode,
    );
  }
  return result.stdout as String;
}
