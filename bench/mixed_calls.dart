/// Reproduce the mixed and strict comparisons in native/mixed_calls.md.
library;

import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'answers.dart';
import 'compare.dart' hide main;
import 'run.dart' show benchmarkPrograms;

const _heap = 'bench/native/heap_calls';
const _lengths = {
  'state': 8000000,
  'collect': 2000000,
  'many': 2000000,
  'local': 8000000,
  'workers': 24000000,
};

// Compute the value of each live prefix directly, independently of the
// representation of objects, their aliases and the collector.
String _answer(String name, int n) {
  var total = 0;
  switch (name) {
    case 'many':
      for (var i = 0; i < n; i++) {
        final square = i.isOdd;
        final a = square ? (i % 40) * (i % 40) : 3 * (i % 50);
        total +=
            a +
            (square ? i % 40 : 0) +
            max<int>(a, 2 * (i % 60)) +
            max<int>(a, 35);
        total += (i % 100 == 0 ? -1 : i - 1) + (i % 3 == 0 ? 1 : 3) + 2 * i + 1;
      }
    case 'collect':
      for (var i = 1; i <= n; i++) {
        final len = (i - 1) % 64 + 1;
        total += len * (2 * i + 1 - len) - i;
      }
    case 'workers':
      return _workers(n, n + 1);
    case 'state' || 'local':
      var value = 17;
      for (var i = 0; i < n; i++) {
        value = ((value << 5) - value + i) % (1 << 24);
        total += value;
      }
      if (name == 'state') return '$total\n$value\n';
      total += value;
    default:
      throw ArgumentError.value(name);
  }
  return '$total\n';
}

String _workers(int n, int m) {
  // Twice the value plus one triples at each iteration modulo 512.
  int result(int h, int k) => ((2 * h + 1) * 3.modPow(k, 512) % 512 - 1) ~/ 2;
  return '${result(37, n) + result(53, m) + n + 7}\n';
}

String _strict(String source) =>
    source.replaceFirst('do {', '').replaceFirst('} while (false);', '');

String _run(String exe, List<String> args) {
  final result = Process.runSync(exe, args);
  if (result.exitCode != 0) {
    throw ProcessException(exe, args, '${result.stderr}', result.exitCode);
  }
  return result.stdout as String;
}

void main(List<String> args) {
  final [base, previous, current, mode, ...names] = args;
  requireCommittedSources(Directory.current.path);
  final scratch = Directory.systemTemp.createTempSync('mixed-');
  try {
    _Measurements(base, previous, current, mode, scratch).run(names);
  } finally {
    scratch.deleteSync(recursive: true);
  }
}

final class _Input(
  final String name,
  final int length,
  final List<String> args,
  final String answer,
  final int work,
);

typedef _Build = ({String id, File source, List<String> options});

final class _Measurements(
  final String base,
  final String previous,
  final String current,
  final String mode,
  final Directory scratch,
) {
  late final extract = referenceSources('bench/native/mixed_calls.md', scratch);
  final target = Abi.current().toString().replaceAll('_', '-');
  late final arch = target.split('-').last;
  bool get hot => mode == 'hot';
  bool get small => mode == 'small';
  String path(String name) => '${scratch.path}/$name';
  void build(String output, List<String> sources) {
    _run('clang', [
      '-O2',
      '-g0',
      '-fwrapv',
      '-pthread',
      if (hot) '-DHOT',
      ...sources,
      '-o',
      path(output),
    ]);
  }

  void run(List<String> names) {
    print('${_run('clang', ['--version']).split('\n').first}, $target');
    void probe(String name, String source) {
      build(name, [
        if (Platform.isMacOS) '-dynamiclib' else ...['-shared', '-fPIC'],
        source,
        if (Platform.isLinux) '-ldl',
      ]);
    }

    final insert = hot && Platform.isMacOS;
    if (insert) probe('hot', '$_heap/hot.c');
    build('clock', [
      if (insert) '-DHOT_PROBE="${path('hot')}"',
      '$_heap/clock.c',
    ]);
    if (mode == 'check' || mode == 'crossover' || hot || mode == 'whole') {
      probe('observe', 'test/parallel/observe.c');
      if (Platform.isLinux) build('trace', ['test/parallel/linux.c']);
      if (mode == 'crossover') {
        _crossover();
        return;
      }
    }
    if (mode == 'apps') {
      _apps();
      return;
    }
    for (final input in names.isEmpty ? _lengths.keys : names) {
      final [name, ...counts] = input.split('=');
      _program(
        name,
        counts.isEmpty ? _lengths[name]! : int.parse(counts.single),
      );
    }
  }

  void _program(String name, int trips) {
    final many = name == 'many';
    final parallel = name == 'workers';
    final length = small ? (many ? 11 : 0) : trips;
    final args = many ? <String>[] : List.filled(11, 'x');
    final n = length + args.length;
    final work = parallel ? 2 * n + 1 : n;
    final answer = '${hot ? '1\n' : ''}${_answer(name, n)}';
    final input = _Input(name, length, args, answer, work);
    File(path('stdout')).writeAsStringSync(answer);
    var program = many
        ? File('test/crossing/objects.dart')
              .readAsStringSync()
              .replaceFirst('i < 20000;', 'i < $length;')
        : File(extract('$name.dart')).readAsStringSync().replaceFirst(
            '${_lengths[name]} + args.length',
            '$length + args.length',
          );
    if (hot) {
      final entry = RegExp(r'void main\(.*\) \{').allMatches(program).single;
      program = program.replaceRange(entry.end, entry.end, '\n  print(1);');
    }
    for (final policy in parallel ? ['0', 'auto', '1,none'] : ['']) {
      final root = many ? _heap : 'bench/native/mixed_calls';
      for (final (label, kernel) in [('c', 'kernel.c'), ('asm', '$arch.S')]) {
        build(label, [
          '-DLENGTH=$length',
          if (!many) ...[
            '-I$_heap',
            '-D${name.toUpperCase()}',
            if (parallel) '-DHELPERS=${policy == '0' ? 0 : 1}',
          ],
          '$root/caller.c',
          '$root/$kernel',
        ]);
        if (_run(path(label), args) != answer) {
          throw StateError('$label $name');
        }
      }
      _commands(input, policy, program);
    }
  }

  void _commands(_Input input, String policy, String program) {
    final name = input.name;
    final parallel = name == 'workers';
    String? measured;
    for (final strict in [false, true]) {
      final options = [
        if (strict) '--only-ssa',
        '--report-backend',
        if (parallel) '--parallel=$policy',
      ];
      final code = strict ? _strict(program) : program;
      final source = File(path('program.dart'))..writeAsStringSync(code);
      final id = [
        name,
        if (!small && input.length != _lengths[name]) '${input.length}',
        if (parallel) policy,
        strict ? 'strict' : 'default',
        mode,
      ].join('-');
      final app = path(id);
      final report = _run(current, [source.path, ...options, '-o', app]);
      final backend = strict || name == 'many' || name == 'local'
          ? 'ssa'
          : 'mixed';
      print('\n$id ${report.trim()}');
      final format = _run('file', ['-b', app]).trim();
      final machine = switch (target) {
        'linux-x64' => 'x86-64',
        'linux-arm64' => 'ARM aarch64',
        'macos-arm64' => 'arm64',
        _ => throw UnsupportedError(target),
      };
      if (!format.startsWith(
            Platform.isMacOS ? 'Mach-O 64-bit' : 'ELF 64-bit',
          ) ||
          !format.contains(machine) ||
          !report.startsWith('backend=$backend target=$target\n') ||
          _run(app, input.args) != input.answer) {
        throw StateError('$id did not run the requested program.');
      }
      final build = (id: id, source: source, options: options);
      if (backend == 'mixed') _requireBodies(name, build);
      if (parallel && (mode == 'check' || hot || mode == 'whole')) {
        final trips = input.length + input.args.length;
        _observe(id, input.args, input.answer, policy, trips, backend == 'ssa');
      }
      final hash = sha256.convert(File(app).readAsBytesSync()).toString();
      print('$format, sha256=$hash');
      if (hash == measured && (mode == 'hot' || mode == 'whole')) {
        print('Same source and executable as the ordinary command.');
        continue;
      }
      measured = hash;
      _measure(input, build);
    }
  }

  // Name the actual crossing, without timing a different binary. Symbols
  // may change file layout but must leave every instruction identical.
  void _requireBodies(String name, _Build build) {
    final (:id, :source, :options) = build;
    final named = path('named');
    final report = _run(current, [
      source.path,
      ...options,
      '--symbols',
      '-o',
      named,
    ]);
    final (bodies, callee) = switch (name) {
      'state' => (['run'], 'step'),
      'collect' => (['run'], 'push'),
      'workers' => (['together', 'mix'], 'observe'),
      _ => throw ArgumentError.value(name),
    };
    final names = _run('nm', [named]).split('\n').map((s) => s.split(' ').last);
    bool present(String prefix, String body) =>
        names.any(RegExp('^$prefix\\.\\d+\\.$body\$').hasMatch);
    final digest = _textHash(named);
    if (!report.startsWith('backend=mixed target=$target\n') ||
        !bodies.every((body) => present('ssa', body)) ||
        !present(r'dart\.import', callee) ||
        digest != _textHash(path(id))) {
      throw StateError('Missing mixed bodies in $id: $bodies -> $callee');
    }
    print('Verified $id SSA $bodies, imported $callee, text sha256=$digest');
  }

  String _textHash(String app) {
    final mac = Platform.isMacOS;
    final headers = mac
        ? _run('otool', ['-l', app])
        : _run('objdump', ['-h', app]);
    final section = RegExp(
      mac
          ? r'sectname __text\s+segname __TEXT\s+addr \S+\s+size (\S+)\s+offset (\d+)'
          : r'^\s*\d+\s+\.text\s+(\S+)\s+\S+\s+\S+\s+(\S+)',
      multiLine: true,
    ).firstMatch(headers)!;
    final size = int.parse(section[1]!, radix: mac ? null : 16);
    final offset = int.parse(section[2]!, radix: mac ? 10 : 16);
    final bytes = File(app).readAsBytesSync();
    return sha256.convert(bytes.sublist(offset, offset + size)).toString();
  }

  void _measure(_Input input, _Build build) {
    final _Input(:name, :length, :args, :answer, :work) = input;
    final (:id, :options, :source) = build;
    final app = path(id);
    switch (mode) {
      case 'check' || 'small':
        if (name != 'many' && _run(app, []) != _answer(name, length)) {
          throw StateError('Unexpected zero-argument answer for $id.');
        }
      case 'revisions':
        _comparePrevious(build, args, ExpectedOutput(answer), work);
      case 'whole' || 'hot':
        compareReferences(
          base,
          app,
          path('c'),
          path('asm'),
          path('stdout'),
          arguments: args,
          options: options,
          nativeTimer: path('clock'),
          work: work,
        );
      case 'sdk':
        if (!compareSdk(
          (current: current, previous: previous),
          source.path,
          path('clock'),
          scratch,
          ExpectedOutput(answer),
          name: id,
          sourceSha256: sha256.convert(source.readAsBytesSync()).toString(),
          rounds: work,
          options: options,
          arguments: args,
        )) {
          exitCode = 1;
        }
      default:
        throw ArgumentError.value(mode);
    }
  }

  // The first sustained crossover pair also sets the minimum for custom
  // worker controls. Short calls may stay on the caller with a fixed budget.
  static const _sustained = [524288, 2097152, 8388608, 24000000];

  void _observe(
    String id,
    List<String> args,
    String answer,
    String policy,
    int trips,
    bool closed,
  ) {
    final key = Platform.isMacOS ? 'DYLD_INSERT_LIBRARIES' : 'LD_PRELOAD';
    final kernel = Platform.isLinux && closed;
    final probe = Process.runSync(
      path(kernel ? 'trace' : id),
      [if (kernel) path(id), ...args],
      environment: {if (!kernel) key: path('observe')},
    );
    final lines = (probe.stderr as String).trim();
    final joined = lines.isNotEmpty;
    final row = RegExp(r'^joined ([1-9]\d*) ([1-9]\d*) ([1-9]\d*)$');
    if (probe.exitCode != 0 ||
        probe.stdout != answer ||
        joined && !lines.split('\n').every(row.hasMatch) ||
        policy == '0' && joined ||
        policy == '1,none' && trips >= _sustained.first && !joined) {
      throw StateError('Thread probe failed for $id ($policy): $lines');
    }
    print('Thread observations $id $policy ${joined ? 'joined' : 'serial'}');
    for (final line in joined ? lines.split('\n') : const <String>[]) {
      final [caller, worker, wall] = line
          .split(' ')
          .skip(1)
          .map(int.parse)
          .toList();
      print('$line overlap=${caller + worker > wall}');
    }
  }

  void _crossover() {
    final original = File(extract('workers.dart')).readAsStringSync();
    final source = File(path('workers.dart'));
    const counts = [0, 4096, 32768, 131072, ..._sustained];
    for (final n in counts) {
      for (final m in [n + 1, if (n == counts.last) n ~/ 8]) {
        final answer = _workers(n, m);
        final program = original
            .replaceFirst('24000000 + args.length', '$n + args.length')
            .replaceFirst('n + 1, 53', 'n + ${m - n}, 53');
        for (final strict in [false, true]) {
          source.writeAsStringSync(strict ? _strict(program) : program);
          final label = "${strict ? 'strict' : 'mixed'}-$n-$m";
          final serial = path('serial');
          final options = [if (strict) '--only-ssa', '--report-backend'];
          _compile(current, (
            id: label,
            source: source,
            options: options,
          ), serial);
          final omitted = sha256.convert(File(serial).readAsBytesSync());
          for (final policy in ['0', 'auto', '1,none']) {
            final id = policy == '0' ? 'serial' : '$label-$policy';
            final build = (
              id: id,
              source: source,
              options: [...options, '--parallel=$policy'],
            );
            final report = _compile(current, build, path(id));
            if (report == null ||
                !report.startsWith('backend=${strict ? 'ssa' : 'mixed'} ')) {
              throw StateError('Unexpected selection for $label $policy');
            }
            if (!strict) _requireBodies('workers', build);
            _observe(id, [], answer, policy, n, strict);
            if (policy == '0') {
              if (omitted != sha256.convert(File(serial).readAsBytesSync())) {
                throw StateError(
                  'The default and zero builds differ for $label',
                );
              }
              continue;
            }
            compareExecutables(
              id,
              serial,
              path(id),
              [],
              ExpectedOutput(answer),
              scratch,
              runs: 16,
              work: n + m,
              nativeTimer: path('clock'),
            );
          }
        }
      }
    }
  }

  // The two CLI applications need to resolve the workspace's pinned
  // packages. Keep only their source copies under the checkout.
  void _apps() {
    final bench = File.fromUri(Platform.script).parent.uri;
    final cache = Directory.fromUri(bench.resolve('.dart_tool/'))..createSync();
    final copies = cache.createTempSync('mixed-');
    try {
      for (final p in benchmarkPrograms(bench, copies)) {
        final answer = benchAnswer(p.name, p.args);
        for (final strict in [false, true]) {
          final id = "${p.name}-${strict ? 'strict' : 'default'}";
          final options = [if (strict) '--only-ssa', '--report-backend'];
          final build = (id: id, source: p.entry, options: options);
          final app = path(id);
          final report = _compile(current, build, app);
          if (report == null) {
            if (_compile(previous, build, path('old')) != null) {
              throw StateError('Lost support for $id');
            }
            continue;
          }
          final file = File(app);
          print(
            '$id ${file.lengthSync()} B, text ${textBytes(app)} B, '
            '${sha256.convert(file.readAsBytesSync())}',
          );
          if (!answer.accepts(_run(app, p.args))) throw StateError(id);
          _comparePrevious(build, p.args, answer, 1);
        }
      }
    } finally {
      copies.deleteSync(recursive: true);
    }
  }

  String? _compile(String compiler, _Build build, String out) {
    final (:id, :options, :source) = build;
    final result = Process.runSync(compiler, [
      source.path,
      ...options,
      '-o',
      out,
    ]);
    if (result.exitCode != 0) {
      final diagnostic = result.stderr.toString();
      if (!options.contains('--only-ssa') ||
          !diagnostic.contains('Not supported yet:')) {
        throw StateError(diagnostic);
      }
      print('$id $compiler refused $diagnostic');
      return null;
    }
    final report = result.stdout.toString().split('\n').first;
    print('$id $compiler $report');
    if (!report.endsWith(' target=$target') ||
        options.contains('--only-ssa') && !report.startsWith('backend=ssa ')) {
      throw StateError(report);
    }
    return report;
  }

  void _comparePrevious(
    _Build build,
    List<String> args,
    ExpectedOutput answer,
    int work,
  ) {
    final id = build.id, app = path(id);
    final old = path('old');
    if (_compile(previous, build, old) == null) return;
    print('Before ${sha256.convert(File(old).readAsBytesSync())}');
    compareExecutables(
      id,
      old,
      app,
      args,
      answer,
      scratch,
      runs: 11,
      work: work,
      nativeTimer: path('clock'),
    );
  }
}
