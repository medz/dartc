import 'dart:convert';
import 'dart:io';

import 'observe.dart';

const leaves = {'direct', 'record', 'select'};
final kinds = {'object': 'o', 'static': 'a', 'shared': mac ? 'dylib' : 'so'};
late String id;
String get work => '${results.path}/matrix/$id';
final raw = File('${results.path}/matrix.jsonl').openWrite();
final hashes = <String, Object>{};

void log(String stage, Map<String, Object> fields) {
  raw.writeln(jsonEncode({'case': id, 'stage': stage, ...fields}));
}

Observation run(
  String stage,
  List<String> args, {
  int? code = 0,
  String? output,
}) {
  final r = args.first.contains('/')
      ? observe(args)
      : (code: 0, out: tool(args), err: '', cost: <String, int>{});
  log(stage, {
    'command': args,
    'code': r.code,
    'stdout': r.out,
    'stderr': r.err,
    ...r.cost,
  });
  check(code == null || r.code == code, [args, r.code, r.err]);
  if (output != null) check(r.out == output, [args, r.out, output]);
  return r;
}

String? generate(
  String source,
  String kind,
  List<String> flags,
  String? backend,
) {
  Directory(work).createSync(recursive: true);
  final name = File(source).uri.pathSegments.last.split('.').first;
  final stem = leaves.contains(name) ? 'leaf' : name;
  final path = kinds.containsKey(kind)
      ? '$work/$stem.${kinds[kind]}'
      : '$work/$stem';
  final strict = flags.contains('--only-ssa');
  final r = run('generation', [
    'build/dartc',
    source,
    ...flags,
    '--report-backend',
    '-o',
    path,
    if (kind != 'exe') ...['--kind', kind, '--header', '$work/$stem.h'],
  ], code: strict ? null : 0);
  if (r.code != 0) {
    check(
      strict &&
          backend != 'ssa' &&
          r.code == 1 &&
          !File(path).existsSync() &&
          r.err.contains('Not supported yet:'),
      r,
    );
    print('$id refused ${r.err}');
    return null;
  }
  final owners = strict
      ? ['ssa']
      : backend == null
      ? ['ssa', 'mixed', 'legacy']
      : [backend];
  check(
    owners.any((owner) => r.out.startsWith('backend=$owner target=$host\n')),
    r,
  );
  print('$id ${r.out.split("\n").first}');
  final details = image(path);
  log('artifact', details);
  if (kind != 'shared' && backend == 'ssa') {
    final key = id.replaceFirst('-strict/', '-default/');
    hashes.putIfAbsent(key, () => details['sha256']!);
    check(hashes[key] == details['sha256'], id);
  }
  return path;
}

void checkLeaf(String caller, String name) {
  const min = -9223372036854775808;
  const max = 9223372036854775807;
  for (final (x, y, sum, selected) in [
    (3, 4, 7, 7),
    (-6, 2, -4, 2),
    (-2, 2, 0, 0),
    (max, 1, min, 1),
    (min, -1, max, max),
  ]) {
    final answer = name == 'select' ? selected : sum;
    run('execute', [caller, '$x', '$y', '1', '0'], output: '1\n$answer\n');
  }
}

void library(String name, String kind, List<String> flags) {
  final source = switch (name) {
    'batch' => 'example/isolate_batch/batch.dart',
    _ when leaves.contains(name) => 'build/control/$name.dart',
    _ => 'test/library/$name.dart',
  };
  final path = generate(source, kind, flags, switch (name) {
    'batch' => 'legacy',
    'features' => 'mixed',
    _ => 'ssa',
  });
  if (path == null) return;
  if (leaves.contains(name) || name == 'steps') {
    run('symbols', ['nm', '-g', path]);
  }
  final input = switch (name) {
    'steps' => ['test/library/caller.c'],
    'features' => ['test/library/features.c'],
    'batch' => ['example/isolate_batch/main.c'],
    _ => ['-fwrapv', '-Ibench/native/heap_calls', 'build/control/leaf.c'],
  };
  for (final lang in ['cc', if (name == 'steps') 'c++']) {
    final caller = '$work/host-$lang';
    run('caller', [
      lang,
      '-O2',
      '-Wall',
      '-Werror',
      '-iquote',
      work,
      '-x',
      lang == 'c++' ? 'c++' : 'c',
      ...input,
      '-c',
      '-o',
      '$work/host.o',
    ]);
    run('link', [
      lang,
      '$work/host.o',
      path,
      if (kind == 'shared') '-Wl,-rpath,$work',
      '-lm',
      '-pthread',
      '-o',
      caller,
    ]);
    log('linked', image(caller));
    if (leaves.contains(name)) {
      checkLeaf(caller, name);
    } else {
      run(
        'execute',
        [caller],
        output: switch (name) {
          'steps' => '5 1 -2147483648 1333333000 10201\n',
          'batch' => 'batch 1: 65 66 0\nbatch 2: 0 90 81\n',
          'features' => '13\n',
          _ => throw StateError(name),
        },
      );
    }
  }
  if (kind == 'shared' && name == 'steps') {
    run('load', ['build/loader', path], output: '5 1333333000\n');
  }
}

void execute(String source, String name, List<String> flags) {
  final decision = source.startsWith('test/programs/');
  final owner = decision
      ? null
      : {'marker', 'collections'}.contains(name)
      ? 'mixed'
      : 'ssa';
  final path = generate(source, 'exe', flags, owner);
  if (path == null) return;
  if (decision) {
    run('execute', [
      path,
    ], output: File('test/programs/$name.out').readAsStringSync());
    return;
  }
  switch (name) {
    case 'sums':
      run('execute', [path], output: '1333333000\n');
    case 'records':
      for (final (args, prefix) in [
        (<String>[], '7\n12\n0'),
        (['throw'], '1\n12\n-1'),
      ]) {
        final r = run('execute', [path, ...args]);
        check(
          r.err.isEmpty &&
              [
                for (final b in [false, true])
                  '$prefix\ntrue\nfalse\nfalse\nfalse\nfalse\n$b\n',
              ].contains(r.out),
          r,
        );
      }
    case 'uncaught':
      final r = run('execute', [path, 'x'], code: 1, output: '');
      check(r.err.contains('marker(1)'), r);
    case 'marker':
      run('execute', [path, 'x'], output: '1\nmarker(1)\n1\n');
    case 'collections':
      final r = run('execute', [path]);
      final lines = r.out.split('\n');
      check(
        lines.take(2).join(',') == 'true,false' &&
            (lines[2].split(',')..sort()).join(',') == '1,2,3' &&
            lines[3] == lines[2] &&
            lines.skip(4).join('\n') ==
                '1\n3,1,2\n3,1,2\n30,11,20\n1,2,3\n1,2,3\n11,20,31\ntrue\n',
        r,
      );
    default:
      throw StateError(name);
  }
}

Future<void> main() async {
  try {
    for (final simplify in [true, false]) {
      for (final strict in [false, true]) {
        final flags = [
          if (!simplify) '--no-simplify-mir',
          if (strict) '--only-ssa',
        ];
        final mode =
            '${simplify ? "mir" : "plain"}-${strict ? "strict" : "default"}';
        for (final name in ['steps', ...leaves, 'features', 'batch']) {
          for (final kind in kinds.keys) {
            if (name == 'batch' && (kind != 'static' || !simplify)) continue;
            if (name == 'features' && kind == 'object') continue;
            id = '$mode/$name/$kind';
            library(name, kind, flags);
          }
        }
        for (final source in [
          'test/library/sums.dart',
          for (final folder in ['test/language', 'test/programs'])
            for (final f in Directory(
              folder,
            ).listSync()..sort((a, b) => a.path.compareTo(b.path)))
              if (f.path.endsWith('.dart')) f.path,
        ]) {
          final name = source.split('/').last.split('.').first;
          id = '$mode/$name/exe';
          execute(source, name, flags);
        }
      }
    }
  } finally {
    await raw.close();
  }
}
