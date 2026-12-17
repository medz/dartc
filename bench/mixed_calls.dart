/// Reproduce the mixed and strict comparisons in native/mixed_calls.md.
library;

import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'answers.dart';
import 'compare.dart' hide main;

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
      // Twice the value plus one triples at each iteration modulo 512.
      int result(int h, int k) =>
          ((2 * h + 1) * 3.modPow(k, 512) % 512 - 1) ~/ 2;
      total = result(37, n) + result(53, n + 1) + n + 7;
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
    final extract = referenceSources('bench/native/mixed_calls.md', scratch);
    final target = Abi.current().toString().replaceAll('_', '-');
    final arch = target.split('-').last;
    final hot = mode == 'hot';
    final small = mode == 'small';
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

    print('${_run('clang', ['--version']).split('\n').first}, $target');
    build('clock', ['$_heap/clock.c']);
    if (mode == 'check') {
      build('observe', [
        if (Platform.isMacOS) '-dynamiclib' else ...['-shared', '-fPIC'],
        'test/parallel/observe.c',
        if (Platform.isLinux) '-ldl',
      ]);
    }
    for (final name in names.isEmpty ? _lengths.keys : names) {
      final many = name == 'many';
      final parallel = name == 'workers';
      final length = small && !many ? 0 : _lengths[name]!;
      final args = many ? <String>[] : List.filled(11, 'x');
      final n = length + args.length;
      final work = parallel ? 2 * n + 1 : n;
      final answer = '${hot ? '1\n' : ''}${_answer(name, n)}';
      final oracle = File(path('stdout'))..writeAsStringSync(answer);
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
            if (!many) ...[
              '-I$_heap',
              '-D${name.toUpperCase()}',
              '-DLENGTH=$length',
              if (parallel) '-DHELPERS=${policy == '0' ? 0 : 1}',
            ],
            '$root/caller.c',
            '$root/$kernel',
          ]);
          if (_run(path(label), args) != answer) {
            throw StateError('$label $name');
          }
        }
        String? measured;
        for (final strict in [false, true]) {
          final options = [
            if (strict) '--only-ssa',
            '--report-backend',
            if (parallel) '--parallel=$policy',
          ];
          final code = strict
              ? program
                    .replaceFirst('do {', '')
                    .replaceFirst('} while (false);', '')
              : program;
          final source = File(path('program.dart'))..writeAsStringSync(code);
          final id = [
            name,
            if (parallel) policy,
            strict ? 'strict' : 'default',
            mode,
          ].join('-');
          final app = path(id);
          final report = _run(current, [source.path, ...options, '-o', app]);
          final backend = strict || many || name == 'local' ? 'ssa' : 'mixed';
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
              _run(app, args) != answer) {
            throw StateError('$id did not run the requested program.');
          }
          final hash = sha256.convert(File(app).readAsBytesSync()).toString();
          print('$format, sha256=$hash');
          if (hash == measured && (mode == 'hot' || mode == 'whole')) {
            print('Same source and executable as the ordinary command.');
            continue;
          }
          measured = hash;
          switch (mode) {
            case 'check' || 'small':
              if (!many && _run(app, []) != _answer(name, length)) {
                throw StateError('Unexpected zero-argument answer for $id.');
              }
              if (parallel && !small) {
                final probe = Process.runSync(
                  app,
                  args,
                  environment: {
                    (Platform.isMacOS ? 'DYLD_INSERT_LIBRARIES' : 'LD_PRELOAD'):
                        path('observe'),
                  },
                );
                if (probe.exitCode != 0 || probe.stdout != answer) {
                  throw StateError('Thread probe failed for $id.');
                }
                print('Thread observations $id ${probe.stderr}');
              }
            case 'revisions':
              final old = path('old');
              final build = Process.runSync(previous, [
                source.path,
                ...options,
                '-o',
                old,
              ]);
              if (build.exitCode != 0) {
                if (!strict ||
                    !build.stderr.toString().contains('Not supported yet:')) {
                  throw StateError('${build.stderr}');
                }
                print('Before refused ${build.stderr}');
                continue;
              }
              print('Before ${build.stdout}');
              compareExecutables(
                id,
                old,
                app,
                args,
                ExpectedOutput(answer),
                scratch,
                runs: 11,
                work: work,
                nativeTimer: path('clock'),
              );
            case 'whole' || 'hot':
              compareReferences(
                base,
                app,
                path('c'),
                path('asm'),
                oracle.path,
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
                sourceSha256: sha256
                    .convert(source.readAsBytesSync())
                    .toString(),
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
      }
    }
  } finally {
    scratch.deleteSync(recursive: true);
  }
}
