import 'dart:io';

import '../../bench/answers.dart';
import '../../bench/compare.dart' hide main;
import '../../bench/run.dart' show BenchmarkProgram, benchmarkPrograms;
import 'applications.dart' show compiler, entries, identify, mixedBodies, timer;
import 'native.dart' show note;
import 'observe.dart';

typedef Case = ({List<String> args, String output});

Case corpus(BenchmarkProgram program, int n) {
  if (program.name == 'dart_style') {
    const code = 'void main() {}\n';
    final paths = [
      for (var i = 0; i < n; i++)
        (File('${entries.path}/u$i.dart')..writeAsStringSync(code)).path,
    ];
    return (args: [...program.args.take(3), ...paths], output: code * n);
  }
  const paragraph = 'See *one* and **two**.\n\n';
  const html = '<p>See <em>one</em> and <strong>two</strong>.</p>\n';
  final file = File('${entries.path}/paragraphs-$n.md')
    ..writeAsStringSync(paragraph * n);
  return (args: [...program.args.take(2), file.path], output: '${html * n}\n');
}

void compare(BenchmarkProgram p, bool pilot) {
  final name = p.name;
  final stamp = identify(p);
  final scratch = Directory('build/start/$name').absolute
    ..createSync(recursive: true);
  final apps = <String>[];
  for (final arm in ['dartc', 'SDK']) {
    final file = '${scratch.path}/app-$arm';
    final command = [
      if (arm == 'SDK') ...[
        Platform.resolvedExecutable,
        'compile',
        'exe',
        p.entry.path,
      ] else ...[
        compiler,
        p.entry.path,
        '--report-backend',
      ],
      '-o',
      file,
    ];
    final r = observe(command);
    check(r.code == 0, r);
    if (arm == 'dartc') {
      check(r.out.startsWith('backend=mixed target=$host\n'), r);
    }
    note({
      'arm': arm,
      'name': name,
      'source': stamp,
      'command': command,
      'stdout': r.out,
      'exit': r.code,
      ...r.cost,
      ...image(file),
    });
    apps.add(file);
  }
  mixedBodies(p, scratch);
  for (final n in name == 'dart_style' ? [1, 128, 768] : [1, 256, 4096]) {
    final (:args, :output) = corpus(p, n);
    final expected = ExpectedOutput(output);
    print('$name $n ${expected.hash}');
    for (final binary in apps) {
      final r = observe([binary, ...args]);
      check(r.code == 0 && expected.accepts(r.out), [
        binary,
        n,
        r.code,
        r.err,
        r.out.length,
      ]);
      note({
        'name': name,
        'input': n,
        'image': hash(binary),
        'args': args,
        'code': r.code,
        'stdout': expected.hash,
        'stderr': r.err,
        'bytes': output.length,
      });
    }
    if (!pilot) {
      compareExecutables(
        '$name-$n',
        apps.first,
        apps.last,
        args,
        expected,
        scratch,
        runs: 18,
        work: n,
        nativeTimer: timer,
      );
    }
  }
}

void main(List<String> args) {
  requireCommittedSources(Directory.current.path);
  for (final p in benchmarkPrograms(
    Directory('bench').absolute.uri,
    entries,
  ).take(2)) {
    compare(p, args.contains('check'));
  }
}
