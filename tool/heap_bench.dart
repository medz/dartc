/// Time the shared heap with the two compilers built on this host.
/// Run `dart run tool/heap_bench.dart <base> <old-dartc> <dartc>`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dartc_compiler/driver.dart';

import '../bench/compare.dart';
import '../bench/run.dart' show BenchmarkProgram, benchmarkPrograms;

const _strict = ['--require-ssa', '--report-backend'];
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
    final suite = _Comparison(base, previous, compiler, scratch);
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
) {
  String path(String file) => '${scratch.path}/$file';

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
    _build(previous, source, before);
    final report = _build(compiler, source, after);
    final pure = report == 'backend=ssa target=$_host';
    if (const {
          'short',
          'kept',
          'lists',
          'objects',
          'wide',
          'links',
        }.contains(name) &&
        !pure) {
      throw StateError('$name requires complete SSA ownership.');
    }
    final strict = path('strict-$name');
    if (pure) {
      _build(compiler, source, strict, strict: true);
      if (_run(strict, args) != expected) {
        throw StateError('$name strict output');
      }
    } else {
      final refused = Process.runSync(compiler, [
        source,
        ..._strict,
        '-o',
        strict,
      ]);
      if (refused.exitCode == 0 ||
          !refused.stderr.toString().contains('Not supported yet:')) {
        throw StateError('$name strict result: ${refused.stderr}');
      }
      print('Strict refusal: ${refused.stderr.toString().split('\n').first}');
    }
    if (name == 'mixed' || name == 'many' || name == 'crossing') {
      if (report != 'backend=mixed target=$_host') throw StateError(report);
      await _contract(name, source, after);
    }
    print('\n| Program | File | Text | Time | Spread | Peak RSS | Gain |');
    print('| --- | ---: | ---: | ---: | ---: | ---: | --- |');
    compareExecutables(name, before, after, args, expected, scratch);
    if (name == 'short' || name == 'kept' || name == 'mixed') {
      _native(name, pure ? strict : after, expected);
    }
  }

  void _native(String name, String binary, String expected) {
    final lists = name == 'short';
    final extract = referenceSources(
      'bench/${lists ? 'lists' : 'heap'}.md',
      scratch,
    );
    if (!lists) extract('cells.h');
    final caller = extract('caller.c');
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
    compareReferences(
      base,
      binary,
      path('c'),
      path('assembly'),
      oracle.path,
      options: name == 'mixed' ? ['--report-backend'] : _strict,
    );
  }
}

/// Compare the CLI artifact with one built under the actual body and call
/// contract. Naming a function in a symbol table cannot establish a call.
Future<void> _contract(String name, String source, String executable) async {
  final library = Uri.file(source).toString();
  final mixed = name == 'mixed';
  final bodies = mixed
      ? {'install', 'build', 'sum'}
      : {'area', 'side', 'larger', 'second', 'link'};
  final built = await buildExecutable(
    source,
    await packagedSdk(hostTarget!),
    CompileOptions(target: hostTarget!),
    contract: SsaExecutableContract(
      allowsLegacy: true,
      requiredBodies: {for (final fn in bodies) (library: library, name: fn)},
      callsToLegacy: {
        if (mixed)
          (
            (library: library, name: 'install'),
            (library: library, name: 'publish'),
          ),
      },
    ),
  );
  final bytes = File(executable).readAsBytesSync();
  if (built.backend != .mixed ||
      sha256.convert(bytes) != sha256.convert(built.bytes)) {
    throw StateError('CLI and contracted API output differ for $name.');
  }
  print(
    'Verified ${built.functions} bodies $bodies${mixed ? ' with install → publish' : ''}.',
  );
}

String _build(
  String compiler,
  String input,
  String output, {
  bool strict = false,
}) {
  final report = _run(compiler, [
    input,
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
