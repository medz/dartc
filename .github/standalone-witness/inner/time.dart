import 'dart:io';

import '../../../bench/answers.dart';
import '../../../bench/compare.dart' hide main;
import '../../control/native.dart';
import '../../control/observe.dart';

final path = File.fromUri(Platform.script).parent.absolute.path;

int lastBytes(int n, int times, int offset, bool fill) {
  if (n == 0 || fill && offset == 0) return 0;
  // The copied byte starts at zero. The int passed to fill starts
  // at -257, which leaves byte 255 followed by 0, 1, ...
  final m = times % 256;
  final tail = fill && m != 0 ? 255 + (m - 1) * (m - 2) ~/ 2 : m * (m - 1) ~/ 2;
  return times ~/ 256 * 32640 + tail;
}

const boundaries = [0, 1, 2, 3, 4, 7, 8, 15, 16, 17, 31, 32, 63, 64, 65, 4097];

void main(List<String> args) {
  final smoke = args.contains('--smoke');
  if (!smoke) prepare();
  for (final fill in [false, true]) {
    final name = fill ? 'memset' : 'memcpy';
    final arms = (
      dartc: '$path/$name-dartc',
      c: '$path/$name-c',
      assembly: '$path/$name-asm',
    );
    final parent = '$path/prior/$name-dartc';
    final changed = hash(parent) != hash(arms.dartc);
    for (final file in [arms.dartc, arms.c, arms.assembly, parent]) {
      note({'file': file, ...image(file)});
    }
    for (final n in boundaries) {
      final offset = n % 16;
      final argv = ['$n', '773', '$offset'];
      final want = '1\n${lastBytes(n, 773, offset, fill)}\n';
      verify(arms, argv, want);
      final run = observe([parent, ...argv]);
      check(run.code == 0 && run.out == want && run.err.isEmpty, run);
    }
    for (final (n, times, offset) in [
      (19, 1, 1),
      (fill ? 24 : 19, 26492213, fill ? 0 : 1),
      (fill ? 4096 : 511, 1852973, fill ? 0 : 7),
      (131073, 19519, 3),
    ]) {
      final argv = ['$n', '$times', '$offset'];
      final want = '1\n${lastBytes(n, times, offset, fill)}\n';
      verify(arms, argv, want);
      for (final hot in [false, true]) {
        final id = "$name-$n-$times-$offset-${hot ? 'hot' : 'whole'}";
        final bytes = times * n;
        print(id);
        if (smoke) {
          for (final file in [arms.dartc, arms.c, arms.assembly, parent]) {
            final r = observe([file, ...argv], timer: timerFor(hot));
            check(r.code == 0 && r.out == want && r.err.isEmpty, r);
          }
        } else {
          if (changed) {
            alternate(id, parent, arms.dartc, argv, want, bytes, hot);
          }
          if (times == 1) {
            shortRun(id, arms, argv, want, hot, work: bytes, rounds: 44);
          } else {
            compare(id, arms, argv, want, ['linuxLeaf($name)'], bytes, hot);
          }
        }
      }
    }
  }
}

void alternate(
  String id,
  String before,
  String current,
  List<String> argv,
  String want,
  int bytes,
  bool hot,
) {
  compareExecutables(
    'revision-$id',
    before,
    current,
    argv,
    ExpectedOutput(want),
    Directory('$path/alternate')..createSync(recursive: true),
    nativeTimer: timerFor(hot),
    work: bytes,
  );
}
