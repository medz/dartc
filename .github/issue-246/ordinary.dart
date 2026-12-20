import 'dart:io';

import '../../bench/compare.dart' show benchOrder;
import 'native.dart' show command, note;
import 'observe.dart';

const arms = ['serial', 'auto', 'fixed', 'control'];
const policies = ['0', 'auto', '1,none'];
const binary = 'build/dartc';
final inputs = File('${results.path}/build.txt').readAsLinesSync();
final source = inputs.first.split(' ').last;
final expected = hash(binary);

void compilers() {
  check(host == 'linux-arm64', host);
  check(source == '.dart_tool/dartc/${hash(source)}/main.dart', source);
  final strict = observe([
    binary,
    source,
    '--report-backend',
    '--only-ssa',
    '-o',
    'build/strict',
  ]);
  check(strict.code == 1 && strict.err.contains('Not supported yet:'), strict);
  check(!File('build/strict').existsSync(), strict);
  note({'strict': strict.code, 'stderr': strict.err, ...strict.cost});
  for (final (i, policy) in policies.indexed) {
    final file = 'build/${arms[i]}';
    command([
      binary,
      source,
      '--report-backend',
      '--parallel=$policy',
      '-o',
      file,
    ], backend: 'mixed');
    if (policy == 'auto') check(hash(file) == expected, file);
    note({'compiler': arms[i], 'policy': policy, ...image(file)});
  }
  File('build/serial').copySync('build/control-copy');
  check(hash('build/control-copy') == hash('build/serial'), 'A/A');
}

String read(String file) => File(file).readAsStringSync().trim();

void run(String arm, int index) {
  final seed = File('build/${arm == "control" ? "control-copy" : arm}')
      .absolute;
  final path = 'build/out-$index-$arm';
  check(!File(path).existsSync(), path);
  final args = [
    'build/dartc-build',
    '--checkout=${Directory.current.path}',
    '--with=${seed.path}',
    path,
  ];
  final load = read('/proc/loadavg');
  final status = File('/sys/fs/cgroup/cpu.stat');
  final before = status.existsSync() ? read(status.path) : '';
  final r = observe(args);
  final after = status.existsSync() ? read(status.path) : '';
  check(r.code == 0 && r.err.isEmpty, r);
  final [entry, detail] = r.out.trim().split('\n');
  check(entry == inputs.first && detail.startsWith('Built $path: '), r.out);
  final stamp = double.parse(detail.split(' ').reversed.elementAt(1));
  final digest = hash(path);
  check(digest == expected, [path, digest]);
  note({
    'index': index,
    'arm': arm,
    'command': args,
    'code': r.code,
    'stdout': r.out,
    'inner_s': stamp,
    'input': hash(seed.path),
    'sha256': digest,
    'size': File(path).lengthSync(),
    'load': load,
    'cpuBefore': before,
    'cpuAfter': after,
    ...r.cost,
  });
  print('$index $arm $detail ${r.cost}');
}

void main() {
  compilers();
  for (var i = 0; i < 12; i++) {
    for (final index in benchOrder(i, arms.length)) {
      run(arms[index], i);
    }
  }
}
