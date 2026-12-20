import 'dart:io';

import '../../../bench/compare.dart' show benchOrder, requireCommittedSources;
import '../../control/observe.dart';
import '../../control/native.dart' show note;

void main() {
  final before = Directory('../base').resolveSymbolicLinksSync();
  final after = Directory.current.path;
  for (final checkout in [before, after]) {
    requireCommittedSources(checkout);
  }
  final driver = File('build/dartc-build').absolute.path;
  final original = '$before/build/dartc', candidate = '$after/build/dartc';
  final baseline = File(original).copySync('build/again').absolute.path;
  final expected = hash(original), current = hash(candidate);
  final variants = [
    (name: 'before', checkout: before, exe: original, sha: expected),
    (name: 'after', checkout: after, exe: candidate, sha: current),
    (name: 'control', checkout: before, exe: baseline, sha: expected),
  ];
  for (final a in variants) {
    check(hash(a.exe) == a.sha, a.exe);
    note({
      'compiler': a.name,
      'driver': hash(driver),
      'checkout': a.checkout,
      'revision': tool(['git', '-C', a.checkout, 'rev-parse', 'HEAD']).trim(),
      ...image(a.exe),
    });
  }
  for (var i = 0; i < 12; i++) {
    for (final k in benchOrder(i, 3)) {
      final a = variants[k];
      final target = File('build/rebuild-$i-$k/dartc').absolute;
      check(!target.existsSync(), target);
      final command = [
        driver,
        '--checkout=${a.checkout}',
        '--with=${a.exe}',
        target.path,
      ];
      final load = tool(['uptime']).trim();
      final r = observe(command);
      check(r.code == 0 && r.err.isEmpty, [command, r]);
      final lines = r.out.trim().split('\n');
      check(
        lines.length == 2 &&
            lines[0].startsWith('Compiler entry ') &&
            lines[1].startsWith('Built ${target.path}: '),
        r.out,
      );
      final inner = double.parse(lines.last.split(' ').reversed.elementAt(1));
      final digest = hash(target.path);
      note({
        'index': i,
        'arm': a.name,
        'command': command,
        'sha256': digest,
        'expected': a.sha,
        'size': target.lengthSync(),
        'inner_s': inner,
        'load': load,
        'code': r.code,
        'stdout': r.out,
        'stderr': r.err,
        ...r.cost,
      });
      print('$i ${a.name} ${lines.last} ${r.cost}');
      check(digest == a.sha, [target, digest, a.sha]);
    }
  }
}
