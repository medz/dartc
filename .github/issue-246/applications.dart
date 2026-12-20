import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../bench/answers.dart';
import '../../bench/compare.dart' hide main;
import '../../bench/run.dart' show BenchmarkProgram, benchmarkPrograms;
import 'observe.dart';
import 'sections.dart';

final compiler = File('build/dartc').absolute.path;
final timer = File('build/clock').absolute.path;
final entries = Directory('build/app-inputs').absolute..createSync();
final log = File('${results.path}/fresh.jsonl');
final inputs = File('${results.path}/inputs.jsonl');

void record(File file, Map<String, Object> row) {
  file.writeAsStringSync('${jsonEncode(row)}\n', mode: FileMode.append);
}

ExpectedOutput contract(BenchmarkProgram p) => switch (p.name) {
  'hello' => ExpectedOutput('hello\n'),
  'sums' => ExpectedOutput('1333333000\n'),
  _ => benchAnswer(p.name, p.args),
};

String identify(BenchmarkProgram p) {
  final source = hash(p.entry.path);
  final files = p.args.map(File.new).where((f) => f.existsSync()).toList();
  final input = sha256.convert([
    for (final file in files) ...file.readAsBytesSync(),
  ]).toString();
  if (p.name == 'dart_style') {
    check(
      files.length == 82 && input == 'd2fa7164c9e2620a3d0069f51f089fc69dc515917435231019372a08d6bbf908',
      input,
    );
  }
  if (p.name == 'markdown') {
    check(
      input ==
          '4ce98bce6eff252a40301422457a4d74046879e37bdfb87110de4a77d8876031',
      input,
    );
  }
  record(inputs, {
    'name': p.name,
    'entry': p.entry.path,
    'source': source,
    'argv': p.args,
    'input': input,
    'stdout': contract(p).hash,
    'dart': Platform.version,
  });
  return source;
}

typedef Variant = ({String owner, List<String> options, ExpectedOutput answer});

List<String> compile(
  BenchmarkProgram p,
  String arm,
  String path,
  Variant? variant,
) => [
  if (arm == 'SDK') ...[
    Platform.resolvedExecutable,
    'compile',
    'exe',
    p.entry.path,
  ] else ...[
    compiler,
    p.entry.path,
    if (variant == null) ...[
      if (arm == 'strict') '--only-ssa',
      '--report-backend',
    ] else
      ...variant.options,
  ],
  '-o',
  path,
];

String? fresh(
  BenchmarkProgram p,
  String arm,
  int round,
  Directory root, {
  String? retain,
  Variant? variant,
}) {
  final sdk = arm == 'SDK', strict = arm == 'strict';
  final path = '${root.path}/$round-$arm/app';
  final out = File(path);
  check(!out.parent.existsSync(), path);
  out.parent.createSync();
  final command = compile(p, arm, path, variant);
  final build = observe(command);
  final row = <String, Object>{
    'name': p.name,
    'arm': arm,
    'round': round,
    'compile': command,
    'code': build.code,
    'stdout': build.out,
    'stderr': build.err,
    'cost': build.cost,
  };
  if (build.code != 0) {
    record(log, row);
    check(
      strict &&
          build.code == 1 &&
          !out.existsSync() &&
          build.err.contains('Not supported yet:'),
      row,
    );
    print('${p.name} $arm refused ${build.err}');
    return null;
  }
  if (!sdk) {
    final owner =
        variant?.owner ??
        ({'dart_style', 'markdown'}.contains(p.name) ? 'mixed' : 'ssa');
    check(
      (!strict || owner == 'ssa') &&
          build.out.startsWith('backend=$owner target=$host\n'),
      row,
    );
  }
  final details = image(path);
  final run = observe([path, ...p.args]);
  final output = sha256.convert(utf8.encode(run.out)).toString();
  record(log, {
    ...row,
    'image': details,
    'run': {
      'code': run.code,
      'cost': run.cost,
      'stdout': output,
      'stderr': sha256.convert(utf8.encode(run.err)).toString(),
      if (round == 0) 'diagnostic': run.err,
    },
  });
  final expected = variant?.answer ?? contract(p);
  check(run.code == 0 && expected.accepts(run.out), [
    command,
    run.code,
    output,
  ]);
  print(
    '${p.name} $arm $round ${build.cost} ${build.out.split("\n").first} -> ${run.code} $output',
  );
  if (retain != null) out.copySync(retain);
  out.parent.deleteSync(recursive: true);
  return details['sha256']! as String;
}

void mixedBodies(BenchmarkProgram p, Directory scratch) {
  final named = '${scratch.path}/named';
  final args = [
    compiler,
    p.entry.path,
    '--symbols',
    '--report-backend',
    '-o',
    named,
  ];
  final r = observe(args);
  check(r.code == 0 && r.out.startsWith('backend=mixed target=$host\n'), r);
  final symbols = tool(['nm', named])
      .split('\n')
      .where((l) => RegExp(r'\bssa\.\d+\.').hasMatch(l))
      .toList();
  final names = p.name == 'dart_style'
      ? ['isDigit', 'isLetter']
      : ['_isLetterOrDigit', 'ParagraphSyntax.canParse'];
  final normal = sha256.convert(codeSection('${scratch.path}/app-dartc'));
  final withNames = sha256.convert(codeSection(named));
  record(inputs, {
    'mixed': p.name,
    'command': args,
    'sha256': normal.toString(),
    'namedText': withNames.toString(),
    'required': names,
    'symbols': symbols,
  });
  check(withNames == normal, p.name);
  for (final name in names) {
    final pattern = RegExp(r'\bssa\.\d+\.' + RegExp.escape(name) + r'(<|$)');
    check(symbols.any(pattern.hasMatch), [p.name, name]);
  }
  final actual = observe([named, ...p.args]);
  check(actual.code == 0 && contract(p).accepts(actual.out), p.name);
}

void measure(BenchmarkProgram p) {
  final source = identify(p);
  final scratch = Directory('build/products/${p.name}').absolute
    ..createSync(recursive: true);
  const arms = ['dartc', 'SDK', 'control'];
  String? ordinary;
  for (var round = 0; round < 11; round++) {
    for (final index in benchOrder(round, arms.length)) {
      final digest = fresh(p, arms[index], round, scratch)!;
      if (index != 1) {
        ordinary ??= digest;
        check(digest == ordinary, 'Non-reproducible output for ${p.name}');
      }
    }
    if (round == 0) {
      final strict = fresh(p, 'strict', round, scratch);
      check(
        strict == ordinary ||
            strict == null && {'dart_style', 'markdown'}.contains(p.name),
        p.name,
      );
    }
  }
  final ok = compareSdk(
    (current: compiler, previous: compiler),
    p.entry.path,
    timer,
    scratch,
    contract(p),
    name: p.name,
    sourceSha256: source,
    rounds: p.name == 'dart_style' ? 82 : 1,
    options: ['--report-backend'],
    arguments: p.args,
  );
  check(ok, p.name);
  if ({'markdown', 'dart_style'}.contains(p.name)) mixedBodies(p, scratch);
  for (final arm in arms) {
    final details = image('${scratch.path}/app-$arm');
    record(inputs, {'warm': p.name, 'arm': arm, ...details});
    if (arm != 'SDK') check(details['sha256'] == ordinary, details);
  }
}

void main(List<String> requested) {
  requireCommittedSources(Directory.current.path);
  final failed = <String>[];
  for (final p in [
    (
      name: 'hello',
      entry: File('build/control/hello.dart').absolute,
      args: <String>[],
    ),
    ...benchmarkPrograms(Directory('bench').absolute.uri, entries),
  ]) {
    if (requested.isNotEmpty && !requested.contains(p.name)) continue;
    try {
      measure(p);
    } catch (error, stack) {
      failed.add(p.name);
      stderr.writeln('${p.name} $error\n$stack');
    }
  }
  check(failed.isEmpty, failed);
}
