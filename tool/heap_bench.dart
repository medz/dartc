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

import 'heap_inputs.dart';

part 'heap_history.dart';
part 'heap_lifetimes.dart';
part 'heap_workloads.dart';

const _strict = ['--only-ssa', '--report-backend'];
const _ssaPrograms = {'short', 'kept', ..._historical, ..._lifetimes, 'scalar'};
const _nativeRounds = {
  'many': 2000000,
  'crossing': 20000,
  'short': 40000,
  'mixed': 40000,
  'kept': 300,
};
final _host = hostTarget!.label.replaceAll('_', '-');

Future<void> main(List<String> args) async {
  final options = [...args];
  final references = options.remove('--references');
  final ssaPrograms = options.remove('--ssa-programs');
  final [base, previous, compiler] = options;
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
      ssaPrograms,
    );
    if (!references) await suite.boundary();
    for (final program in _programs(scratch)) {
      if (!references ||
          _nativeRounds.containsKey(program.name) ||
          _historical.contains(program.name)) {
        await suite.compare(program);
      }
    }
    for (final name in _lifetimes) {
      await suite._lifetime(name);
    }
  } finally {
    scratch.deleteSync(recursive: true);
  }
}

final class _Comparison(
  final String base,
  final String previous,
  final String compiler,
  final Directory scratch,
  final String timer,
  final bool references,
  final bool ssaPrograms,
) {
  late final Map<String, double> _listTimes;
  final _objectTimes = <String, Map<String, double>>{};

  String path(String file) => '${scratch.path}/$file';

  void _controls() {
    const none = <String>[];
    for (final (name, answer, args) in [
      ('collection/grants', '41\n73\n', none),
      ('collection/storage', '', none),
      ('collection/renew', '', none),
      ('parallel/products', '2000002\n', none),
      ('collection/lengths', '3755142\n0\n', none),
      ('parallel/output', '5\n' * 403, ['0']),
    ]) {
      final control = File('test/$name.dart').absolute.path;
      for (final strict in [false, true]) {
        final program = path('control-$strict');
        final report = _build(compiler, control, program, strict: strict);
        if (report != 'backend=ssa target=$_host' ||
            _run(program, args) != answer) {
          throw StateError('$name failed.');
        }
        print('$name strict=$strict $report');
      }
    }
  }

  Future<void> boundary() async {
    _controls();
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
      ('loops', '1954913424\n', ['24000000', '24000001']),
      ('products', '120000002\n', ['parallel']),
      ('output', '4294967294\n' * 403, ['-1']),
      ('values', 'ok\n', ['parallel']),
      ('ownership', '906\nbalanced\n', [owner, 'parallel']),
      ('events', '120000012\n', ['parallel']),
      ('leases', '120000190\n', ['parallel']),
      ('anchors', '120000190\n', ['parallel']),
      ('observations', 'observed\n', <String>[]),
      ('heap', '16809984\n', <String>[]),
    ]) {
      final directory = switch (name) {
        'events' || 'leases' || 'anchors' => 'collection',
        'loops' || 'output' || 'products' => 'parallel',
        _ => 'crossing',
      };
      final closed = directory != 'crossing';
      final entry = File('test/$directory/$name.dart');
      print('\n### $name worker ownership\n');
      final independent =
          closed && name != 'output' || name == 'values' || name == 'ownership';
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
        if (report != 'backend=$backend target=$_host') {
          throw StateError(report);
        }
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
        if (name == 'loops') {
          observeBatch(
            binary,
            probe,
            'chained --parallel=$policy',
            args: [args.first, 'then', args.last],
            expected: '1910840427\n',
            serial: true,
          );
        }
      }
      if (independent && !overlapped) {
        throw StateError('No measured native thread overlap in $name.');
      }
    }
  }

  Future<void> compare(BenchmarkProgram p) async {
    final name = p.name;
    print('\n## $name\n');
    final expected = _answer(p);
    final rounds =
        _nativeRounds[name] ??
        switch (name) {
          'lists' => 2000,
          'record_sum' || 'sum' => 4000000,
          'sieve' => 8,
          'trees' => 65536 + 4096 + 256 + 16,
          _ => 1,
        };
    final binary = await _measure(p, name, expected, rounds);
    if (binary == null) return;
    if (_historical.contains(name)) {
      await _history(p, binary, expected.value, rounds);
    }
    if (name == 'many' || name == 'crossing') {
      _objectTimes[name] = _native(name, binary, expected.value, rounds);
      if (_objectTimes.length == 2) {
        _hot(
          'objects loop',
          _objectTimes['crossing']!,
          _objectTimes['many']!,
          2000000 - 20000,
        );
      }
    }
    if (name == 'short' || name == 'kept' || name == 'mixed') {
      await _work(name, p.entry, binary, expected.value);
    }
  }

  Future<String?> _measure(
    BenchmarkProgram p,
    String id,
    ExpectedOutput expected,
    int work,
  ) async {
    final BenchmarkProgram(:name, :entry, :args) = p;
    final before = _prior(p, id, expected);
    final source = entry.absolute.path;
    final product = path(id == name ? 'dartc-$id' : id);
    final report = _build(compiler, source, product);
    if (_ssaPrograms.contains(name) && report != 'backend=ssa target=$_host') {
      throw StateError('$id requires complete SSA ownership.');
    }
    print('Required stdout SHA-256 `${expected.hash}`.');
    if (!expected.accepts(_run(product, args))) throw StateError(id);
    await _contract(name, source, product, backend: report);
    final original = _hash(product);
    final strict = _checkStrict(compiler, p, id, report, expected);
    if (strict == null && ssaPrograms) {
      print('Mixed program verified. No SSA timing for $id.');
      return null;
    }
    if (strict != null && _hash(strict) != original) {
      throw StateError('Default and strict SSA images differ for $id.');
    }
    final binary = strict ?? product;
    _measureChange(id, before, binary, args, expected, work);
    if (!references) _sdk(name, entry, work, expected, args);
    return binary;
  }

  String? _prior(
    BenchmarkProgram program,
    String name,
    ExpectedOutput expected,
  ) {
    final id = 'before-$name';
    final file = path(id);
    final report = _build(previous, program.entry.absolute.path, file);
    final strict = _checkStrict(previous, program, id, report, expected);
    if (!ssaPrograms) return file;
    if (strict != null) {
      if (_hash(strict) != _hash(file)) {
        throw StateError(
          'Baseline default and strict images differ for $name.',
        );
      }
      return strict;
    }
    if (!expected.accepts(_run(file, program.args))) throw StateError(id);
    print('Baseline $name verified. No pure SSA baseline.');
    return null;
  }

  void _measureChange(
    String name,
    String? before,
    String after,
    List<String> arguments,
    ExpectedOutput expected,
    int work,
  ) {
    if (before == null) return;
    print('\n| Program | File | Text | Time | Spread | Peak RSS | Gain |');
    print('| --- | ---: | ---: | ---: | ---: | ---: | --- |');
    compareExecutables(
      name,
      before,
      after,
      arguments,
      expected,
      scratch,
      nativeTimer: timer,
      work: work,
    );
  }

  String? _checkStrict(
    String tool,
    BenchmarkProgram program,
    String name,
    String backend,
    ExpectedOutput expected,
  ) {
    final strict = path(name.startsWith('long-') ? name : 'strict-$name');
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
    final baseTimes = _native(name, binary, answer, rounds);
    if (name == 'short') _listTimes = baseTimes;
    const factor = 16;
    final count = rounds * factor;
    final batch = File(path('long-$name.dart'))
      ..writeAsStringSync(_repeat(source, rounds, count));
    final expected = '${factor * int.parse(answer.trim())}\n';
    print('\n### $count rounds\n');
    final longer = await _measure(
      (entry: batch, name: name, args: []),
      'long-$name',
      ExpectedOutput(expected),
      count,
    );
    final times = _native(
      name,
      longer!,
      expected,
      count,
      rounds: (rounds, count),
    );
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
      options: _ssaPrograms.contains(name) || ssaPrograms
          ? _strict
          : ['--report-backend'],
    );
    if (compare(source)) return;
    if (_resources.contains(name)) {
      print('Supplemental SDK run with an iterative caller.');
      compare(
        File(path('iterative-$name.dart'))
          ..writeAsStringSync(_iterativeCaller(source)),
      );
      return;
    }
    if (name != 'short') return;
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
    return _compareKernels(
      binary,
      expected,
      work,
      (source) => [if (name == 'mixed') '-DMIXED', caller, extract(source)],
      options: calls || name == 'mixed' ? ['--report-backend'] : _strict,
    );
  }

  Map<String, double> _compareKernels(
    String binary,
    String expected,
    int work,
    List<String> Function(String) inputs, {
    List<String> arguments = const [],
    List<String> options = _strict,
  }) {
    final arch = _host.split('-').last;
    for (final (tool, ext) in [('c', 'kernel.c'), ('assembly', '$arch.S')]) {
      _run('clang', [
        '-O2',
        '-g0',
        '-fwrapv',
        ...inputs(ext),
        '-o',
        path(tool),
      ]);
      _image(path(tool));
    }
    final oracle = File(path('expected'))..writeAsStringSync(expected);
    return compareReferences(
      base,
      binary,
      path('c'),
      path('assembly'),
      oracle.path,
      work: work,
      options: options,
      arguments: arguments,
      nativeTimer: timer,
    );
  }
}

/// Compare the CLI artifact with one built under the actual body and call
/// contract. Naming a function in a symbol table cannot establish a call.
Digest _hash(String path) => sha256.convert(File(path).readAsBytesSync());

Future<void> _contract(
  String name,
  String source,
  String executable, {
  String policy = '0',
  String? backend,
}) async {
  final library = Uri.file(source).toString();
  final (bodies, incoming, edges) = _mixedCalls(name);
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
      'exit ${result.exitCode}\n${result.stderr}',
      result.exitCode,
    );
  }
  return result.stdout as String;
}
