/// Time the shared heap with the two compilers built on this host.
/// Run `dart run tool/heap_bench.dart <base> <old-dartc> <dartc>`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dartc/compiler_api.dart' show Parallelism;
import 'package:dartc_compiler/driver.dart';

import '../bench/compare.dart';
import '../bench/parallel.dart' show buildProbe, observeBatch;
import '../bench/run.dart' show BenchmarkProgram, benchmarkPrograms;

const _strict = ['--only-ssa', '--report-backend'];
final _host = hostTarget!.label.replaceAll('_', '-');

Future<void> main(List<String> args) async {
  final [base, previous, compiler] = args;
  requireCommittedSources(Directory.current.path);
  final scratch = Directory('.dart_tool').absolute.createTempSync('heap-');
  try {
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
    final suite = _Comparison(base, previous, compiler, scratch, timer);
    await suite.boundary();
    for (final program in _programs(scratch)) {
      await suite.compare(program);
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

final class _Comparison(
  final String base,
  final String previous,
  final String compiler,
  final Directory scratch,
  final String timer,
) {
  String path(String file) => '${scratch.path}/$file';

  Future<void> boundary() async {
    final probe = buildProbe(scratch);
    for (final (name, expected, args) in [
      ('values', 'ok\n', ['parallel']),
      ('heap', '16809984\n', <String>[]),
    ]) {
      final entry = File('test/crossing/$name.dart');
      print('\n### $name worker ownership\n');
      for (final policy in ['0', 'auto', '1,none']) {
        final binary = path('$name-$policy');
        final source = entry.absolute.path;
        final report = _build(compiler, source, binary, policy: policy);
        if (report != 'backend=mixed target=$_host') throw StateError(report);
        await _contract(name, source, binary, policy: policy);
        observeBatch(
          binary,
          probe,
          '$name --parallel=$policy',
          args: args,
          expected: expected,
          serial: name == 'heap' || policy == '0',
        );
      }
    }
  }

  Future<void> compare(BenchmarkProgram p) async {
    final BenchmarkProgram(:name, :entry, :args) = p;
    final source = entry.absolute.path;
    // The 40,000 recursive calls exceed the VM stack. The published
    // probe gives the result independently of either compiler.
    final expected = name == 'short'
        ? File(referenceSources('bench/lists.md', scratch)('stdout'))
              .readAsStringSync()
        : _run(Platform.resolvedExecutable, [source, ...args]);
    print('\n## $name\n');
    print('Checked stdout SHA-256 `${sha256.convert(utf8.encode(expected))}`.');
    final before = path('before-$name'), after = path('dartc-$name');
    final oldReport = _build(previous, source, before);
    _checkStrict(previous, p, 'before-$name', oldReport, expected);
    final report = _build(compiler, source, after);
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
    if (name == 'mixed' || name == 'many' || name == 'crossing') {
      if (report != 'backend=mixed target=$_host') throw StateError(report);
      await _contract(name, source, after);
    }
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
    );
    if (name == 'many' || name == 'crossing') {
      _native(name, after, expected);
    }
    if (name == 'short' || name == 'kept' || name == 'mixed') {
      await _work(name, entry, strict ?? after, expected);
    }
  }

  String? _checkStrict(
    String tool,
    BenchmarkProgram program,
    String name,
    String backend,
    String expected,
  ) {
    final strict = path('strict-$name');
    final source = program.entry.absolute.path;
    if (backend == 'backend=ssa target=$_host') {
      _build(tool, source, strict, strict: true);
      if (_run(strict, program.args) != expected) throw StateError(name);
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
    final rounds = name == 'kept' ? 300 : 40000;
    final baseTimes = _native(name, binary, answer);
    const factor = 16;
    final count = rounds * factor;
    final batch = File(path('long-$name.dart'))
      ..writeAsStringSync(_repeat(source, rounds, count));
    final expected = '${factor * int.parse(answer.trim())}\n';
    print('\n### $count rounds\n');
    final longer = path('long-$name');
    final report = _build(compiler, batch.path, longer);
    if (_run(longer, const []) != expected) throw StateError(name);
    final mixed = name == 'mixed';
    if (mixed) {
      if (report != 'backend=mixed target=$_host') throw StateError(report);
      await _contract(name, batch.path, longer);
    } else {
      if (report != 'backend=ssa target=$_host') throw StateError(report);
      _build(compiler, batch.path, longer, strict: true);
    }
    final times = _native(name, longer, expected, rounds: (rounds, count));
    print('\nAdditional work per round in nanoseconds, excluding fixed costs');
    for (final MapEntry(:key, :value) in times.entries) {
      final nanos = (value - baseTimes[key]!) * 1000 / (count - rounds);
      print('- $key ${nanos.toStringAsFixed(1)}');
    }
  }

  Map<String, double> _native(
    String name,
    String binary,
    String expected, {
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
}) async {
  final library = Uri.file(source).toString();
  final bodies = switch (name) {
    'mixed' => {'install', 'build', 'sum'},
    'heap' => {'combine', 'first', 'update'},
    'values' => {'choose', 'outer', 'score'},
    _ => {'area', 'side', 'larger', 'second', 'link'},
  };
  final edge = switch (name) {
    'mixed' => ('install', 'publish'),
    'values' => ('outer', 'append'),
    _ => null,
  };
  final built = await buildExecutable(
    source,
    await packagedSdk(hostTarget!),
    CompileOptions(
      target: hostTarget!,
      parallel: Parallelism.tryParse(policy)!,
    ),
    contract: SsaExecutableContract(
      allowsLegacy: true,
      requiredBodies: {for (final fn in bodies) (library: library, name: fn)},
      callsToLegacy: {
        if (edge case (final from, final to))
          ((library: library, name: from), (library: library, name: to)),
      },
    ),
  );
  final bytes = File(executable).readAsBytesSync();
  if (built.backend != .mixed ||
      sha256.convert(bytes) != sha256.convert(built.bytes)) {
    throw StateError('CLI and contracted API output differ for $name.');
  }
  print(
    'Verified ${built.functions} bodies $bodies${edge == null ? '' : ' with ${edge.$1} → ${edge.$2}'}.',
  );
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
