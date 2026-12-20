import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../bench/answers.dart';

final class Call(
  final List<String> args,
  final String expected, {
  final int status = 0,
  final String error = '',
  final String? other,
}) {
  bool accepts(ProcessResult p) =>
      p.exitCode == status &&
      (p.stdout == expected || p.stdout == other) &&
      (error.isEmpty ? p.stderr == '' : (p.stderr as String).contains(error));
}

Call plain(String s) => Call(const [], s);
Call named(String arg, String s) => Call([arg], s);

Map<String, List<Call>> collections() => {
  // The same outputs and allowed choices as the repository's named tests.
  for (final (name, _, output) in [
    ('anchors', 'a keyed resource across nested detaches', '202\n'),
    (
      'bytes',
      'fixed byte and Boolean arrays',
      '7\n518\n7\n-1\n7\n-1\n-1\n-1\n',
    ),
    (
      'conditions',
      'live pairs across conditional evaluations',
      '-2\n3\n5\n3\n2\n4\n从2到4。\n-9223372036854775808 0 -1\n20\n',
    ),
    ('contexts', 'empty, shared and receiver contexts', '108\n16\n19\n'),
    ('events', 'active Dart finalizer attachments', '24\n'),
    ('grants', 'individual objects in the same grant', '41\n73\n'),
    ('grid', 'intersecting sets of byte flags', '0\n29\n43\n371\n1551\n'),
    (
      'layers',
      'disjoint subtrees and a retained root',
      '5\n26\n89\n278\n845\n',
    ),
    ('leases', 'native resources kept across scalar work', '202\n'),
    (
      'lengths',
      'an external count and two tails across refills',
      '3755142\n0\n',
    ),
    ('links', 'bounded chains in both field orders', '0\n0\n2114568\n'),
    ('objects', 'objects', '55692097\n'),
    ('properties', 'conditional values and weak handles', '412341\n'),
    ('renew', 'new arrays after the last owner dies', ''),
    ('scan', 'unaligned byte scans', '0\n4\n8\n9\n14\n0\n190\n'),
    ('table', 'visible marks between rows', '0\n8\n55\n449\n3286\n9471\n'),
    ('storage', 'array elements across large allocations', ''),
    ('wide', 'objects wider than a heap line', '4614300\n'),
  ])
    'test/collection/$name': [plain(output)],
  'test/collection/relocated': [plain('105\n'), named('leaf', '72\n')],
  'test/collection/handles': [plain('1\n2\n')],
  'test/collection/slots': [
    Call(['66', '64'], '1\n4422\n'),
    Call(['3', '4097'], '1\n12\n'),
  ],
};
Map<String, List<Call>> parallel() => {
  'test/parallel/loops': [
    Call(['24000000', '24000001'], '1954913424\n'),
    Call(['24000000', 'then', '24000001'], '1910840427\n'),
    Call(['-1', '0'], '90\n'),
  ],
  'test/parallel/shutdown': [
    Call(['24000000', '24000001', '7'], '1954913424\n7\n'),
    Call(
      ['24000000', '24000001', 'bad'],
      '1954913424\n',
      status: 1,
      error: 'FormatException',
    ),
  ],
  'test/parallel/output': [
    named('-1', '4294967294\n' * 403),
    Call(['x'], '', status: 1, error: 'FormatException'),
    Call([], '', status: 1, error: 'StateError'),
  ],
  'test/parallel/pair': [
    plain('4722960623380085505\n'),
    named('one', '2359680311630391303\n'),
    Call(['one', 'two'], '686901\n'),
  ],
  'test/parallel/group': [named('250000', '-5212853922793383641\n')],
  'test/parallel/batches': [plain('-7041138326721916728\n')],
  'test/parallel/private': [
    plain('1783104163300195777\n'),
    named('sum', '1000004500006500033\n'),
    Call(['seed', 'bias'], '1500014500040\n'),
    Call(['fixed', 'and', 'variable'], '-4447067815576295392\n'),
  ],
  'test/parallel/products': [plain('2000002\n')],
  'test/parallel/serial': [
    plain(
      '1000003\n2000000\n12\n2000000\n2000012\n2000002\n3\n2000000\n4000012\n5208364583375000\n500000500000\n',
    ),
  ],
  'test/parallel/throws': [plain('17\n')],
  'test/parallel/words': [plain('75\n0\n'), named('effects', '76\n12\n')],
};

Map<String, List<Call>> cases() {
  final cases = <String, List<Call>>{
    ...collections(),
    'test/iteration/bounds': [
      Call(['-3', '2'], '3906\n'),
      Call(['9223372036854775804', '9223372036854775807'], '156\n'),
      Call(['-9223372036854775808', '-9223372036854775806'], '31\n'),
    ],
    'test/iteration/walk': [
      Call(['5', '100'], '15\n'),
      Call(['0', '10'], '0\n'),
    ],
    'test/library/sums': [plain('1333333000\n')],
    'test/values/roots': [
      plain('45\n45\n45\n210\n45\n'),
      named('x', '55\n55\n55\n231\n55\n'),
    ],
    'test/values/words': [
      plain(
        '1\n水𝄞0\nnull\nfalse\ntype\nmark(0)\nø\ntrue\nnull\n1.25\n𝄞�|�\n',
      ),
      named(
        'x',
        '水𝄞1\n2\nnull\nfalse\ntype\nmark(1)\nø\ntrue\nnull\n1.25\n𝄞�|�\n',
      ),
    ],
    'test/language/records': [records(false), records(true)],
    'test/language/uncaught': [
      Call(['x'], '', status: 1, error: 'marker(1)'),
    ],
    ...parallel(),
    for (final name in ['lists', 'kept', 'trees', 'sieve'])
      'bench/programs/$name': [plain(benchAnswer(name, []).value)],
    for (final name in ['sum', 'record_sum'])
      'bench/programs/$name': [
        for (final seed in ['37', '-1', '-9223372036854775808', '0xffff'])
          named(seed, benchAnswer(name, [seed]).value),
      ],
  };
  for (final f in Directory('test/programs').listSync().whereType<File>()) {
    if (!f.path.endsWith('.out')) continue;
    cases[f.path.substring(0, f.path.length - 4)] = [
      plain(f.readAsStringSync()),
    ];
  }
  return cases;
}

Call records(bool thrown) {
  final first = thrown ? '1\n12\n-1' : '7\n12\n0';
  final prefix = '$first\ntrue\nfalse\nfalse\nfalse\nfalse\n';
  return Call(
    [if (thrown) 'throw'],
    '${prefix}true\n',
    other: '${prefix}false\n',
  );
}

final bucket = File.fromUri(Platform.script).parent;
final root = bucket.path;
final compiler = Platform.environment['COMPILER'] ?? 'build/dartc';
final uid = (Process.runSync('id', ['-u']).stdout as String).trim();
final cpu = (Process.runSync('uname', ['-m']).stdout as String).trim();
final target = switch (cpu) {
  'aarch64' => 'linux-arm64',
  'x86_64' => 'linux-x64',
  _ => throw UnsupportedError(cpu),
};
final journal = File('$root/execution.jsonl');
final bad = <String>[];
void record(Map<String, Object?> row) =>
    journal.writeAsStringSync('${jsonEncode(row)}\n', mode: FileMode.append);
String digest(String path) =>
    sha256.convert(File(path).readAsBytesSync()).toString();
String variant = '';

const limit = ['prlimit', '--stack=8388608:8388608', '--'];
ProcessResult isolated(List<String> args) {
  final command = [if (uid != '0') 'sudo', ...limit, ...args];
  return Process.runSync(command.first, command.skip(1).toList());
}

// A host could silently supply a dynamic loader. Require the same code and
// observations inside an empty root as well as in the regular file system.
bool mappings(ProcessResult r, String image, File log, Call c, String output) {
  final report = r.stderr as String;
  log.writeAsStringSync(report);
  final images = <String>{};
  for (final line in const LineSplitter().convert(report)) {
    if (!RegExp(r'^[0-9a-f]+-[0-9a-f]+ ').hasMatch(line)) continue;
    final columns = line.split(RegExp(r'\s+'));
    if (columns[1].contains('wx')) return false;
    if (columns.length >= 6 && columns[5].startsWith('/')) {
      images.add(columns.skip(5).join(' '));
    }
  }
  return r.exitCode == c.status &&
      r.stdout == output &&
      (c.error.isEmpty || report.contains(c.error)) &&
      report.contains('# exec\n') &&
      report.contains('# exit\n') &&
      images.length == 1 &&
      images.single == image;
}

void check(String name, Call c, int index) {
  final path = '$root/$variant/$name';
  final tag = '$path-$index';
  final r = isolated([
    'chroot',
    '--userspec=65534:65534',
    '$path.empty',
    '/app',
    ...c.args,
  ]);
  File('$tag.out').writeAsStringSync(r.stdout);
  File('$tag.err').writeAsStringSync(r.stderr);
  final match = c.accepts(r);
  final host = [...limit, '$root/show', path, ...c.args];
  final trace = Process.runSync(host.first, host.skip(1).toList());
  final file = File(path).resolveSymbolicLinksSync();
  final outer = mappings(trace, file, File('$tag.maps'), c, r.stdout);
  final inside = isolated(['$root/show', '--empty', '$path.empty', ...c.args]);
  final inner = mappings(inside, '/app', File('$tag.empty.maps'), c, r.stdout);
  final report = inside.stderr as String;
  final clones = [
    for (final hit in RegExp(
      r'^# clone (-?\d+)$',
      multiLine: true,
    ).allMatches(report))
      int.parse(hit[1]!),
  ];
  final bool scheduled;
  if (name == 'test-parallel-loops' && variant == 'fixed') {
    scheduled = index == 0
        ? clones.length == 1 && clones.single > 0
        : clones.isEmpty;
  } else {
    scheduled = true;
  }
  final maps =
      outer &&
      inner &&
      scheduled &&
      report.startsWith('# isolated uid=65534 gid=65534 stack=8388608\n');
  record({
    'name': name,
    'variant': variant,
    'args': c.args,
    'exit': r.exitCode,
    'expected': c.status,
    'answer': match,
    'maps': maps,
    'mapExit': trace.exitCode,
    'outer': outer,
    'inner': inner,
    'clones': clones,
    'innerExit': inside.exitCode,
    'stdout': digest('$tag.out'),
    'stderr': digest('$tag.err'),
  });
  if (!match || !maps) {
    bad.add('$variant $name $index answer=$match maps=$maps');
  }
}

void hosted(Map<String, Object?> info, String path, Call call) {
  final run = Process.runSync(path, call.args);
  File('$path.hosted.out').writeAsStringSync(run.stdout);
  File('$path.hosted.err').writeAsStringSync(run.stderr);
  final elf = Process.runSync(
    'readelf',
    ['-Wldhs', path],
    environment: {'LC_ALL': 'C'},
  );
  File('$path.elf').writeAsStringSync(elf.stdout);
  final ok = call.accepts(run);
  record({
    ...info,
    'sha256': digest(path),
    'hostExit': run.exitCode,
    'hostAnswer': ok,
  });
  final report = info['backend'];
  if ((report != 'backend=legacy target=$target' &&
          report != 'backend=mixed target=$target') ||
      !ok ||
      elf.exitCode != 0) {
    bad.add('$path report=$report hostAnswer=$ok');
  }
}

void run(String source, List<Call> calls, List<String> flags) {
  final name = source.replaceAll('/', '-');
  final path = '$root/$variant/$name';
  final args = ['$source.dart', '--report-backend', ...flags, '-o', path];
  final build = Process.runSync(compiler, args);
  File('$path.build').writeAsStringSync('${build.stdout}${build.stderr}');
  final ssa =
      build.exitCode == 0 &&
      build.stdout == 'backend=ssa target=$target\n' &&
      build.stderr == '';
  final info = <String, Object?>{
    'name': name,
    'variant': variant,
    'args': args,
    'input': digest('$source.dart'),
    'status': build.exitCode,
    'backend': (build.stdout as String).split('\n').first,
    'ssa': ssa,
  };
  if (!ssa) {
    if (source.startsWith('test/programs/') &&
        variant == 'default' &&
        build.exitCode == 0) {
      hosted(info, path, calls.single);
      return;
    }
    record(info);
    if (!source.startsWith('test/programs/') ||
        build.exitCode != 1 ||
        !(build.stderr as String).contains('Not supported yet:')) {
      bad.add('$variant $name backend=${build.stdout} ${build.stderr}');
    }
    return;
  }
  final binary = File(path);
  final elf = Process.runSync(
    'readelf',
    ['-Wldhs', path],
    environment: {'LC_ALL': 'C'},
  );
  final headers = elf.stdout as String;
  File('$path.elf').writeAsStringSync(headers);
  final clear =
      elf.exitCode == 0 &&
      headers.contains(cpu == 'aarch64' ? 'AArch64' : 'X86-64') &&
      !RegExp(r'INTERP|\(NEEDED\)|\bUND[ \t]+\S').hasMatch(headers) &&
      RegExp(r'GNU_STACK[^\n]+\bRW\b').hasMatch(headers);
  record({
    ...info,
    'elf': clear,
    'bytes': binary.lengthSync(),
    'sha256': digest(path),
  });
  if (!clear) bad.add('$variant $name ELF');
  final empty = Directory('$path.empty')..createSync();
  binary.copySync('${empty.path}/app');
  if (empty.listSync().length != 1) throw StateError('unisolated');
  for (final (i, c) in calls.indexed) {
    check(name, c, i);
  }
}

void main(List<String> args) {
  final inputs = cases();
  final modes = {
    'default': <String>[],
    'strict': ['--only-ssa'],
    'plain': ['--only-ssa', '--no-simplify-mir', '--symbols'],
    'parallel': ['--only-ssa', '--parallel=auto', '--symbols'],
    'fixed': ['--only-ssa', '--parallel=1,none', '--symbols'],
  };
  record({
    'compiler': digest(compiler),
    'target': target,
    'inputs': inputs.length,
    'modes': modes,
  });
  for (final entry in modes.entries) {
    variant = entry.key;
    if (args.isNotEmpty && !args.contains(variant)) continue;
    Directory('$root/$variant').createSync();
    for (final input in inputs.entries) {
      print('$variant ${input.key}');
      run(input.key, input.value, entry.value);
    }
  }
  print('examined ${inputs.length} sources on $target');
  if (bad.isNotEmpty) {
    stderr.writeln(bad.join('\n'));
    exitCode = 1;
  }
}
