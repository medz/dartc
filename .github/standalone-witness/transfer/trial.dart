import 'dart:io';

import '../../../bench/answers.dart';
import '../../../bench/compare.dart' hide main;
import '../../control/native.dart' show prepare, timerFor;
import '../move/run.dart' show oracle;

final here = File.fromUri(Platform.script).parent.absolute;
final root = Directory('${here.path}/../move').absolute.path;
final initial = File('$root/leaf.o.bin').readAsBytesSync();

void main(List<String> args) {
  final timed = args.contains('--measure');
  if (timed) prepare();
  final candidates = args.contains('--aligned')
      ? ['aligned']
      : ['edge', 'pair'];
  for (final tag in ['leaf-0', 'leaf-1', 'app-auto', 'app-1,none']) {
    final parent = File('$root/$tag');
    final data = parent.readAsBytesSync();
    final index = [
      for (int i = 0; i <= data.length - initial.length; i++)
        if (initial.indexed.every((p) => p.$2 == data[i + p.$1])) i,
    ].single;
    for (final name in candidates) {
      final base = '${here.path}/$name-$tag';
      final bytes = File('${here.path}/$name.bin').readAsBytesSync();
      if (bytes.length > initial.length) throw StateError('growth');
      if (!timed) {
        final dst = parent.copySync(base);
        final trial = parent.readAsBytesSync()
          ..setRange(index, index + bytes.length, bytes);
        dst.writeAsBytesSync(trial);
        final cases = check(dst.path);
        print(
          '$base offset=$index bytes=${initial.length}->${bytes.length} cases=$cases',
        );
      } else {
        time(name, tag, parent.path, base);
      }
    }
  }
}

int check(String path) {
  int count = 0;
  for (final n in [
    2,
    7,
    31,
    32,
    33,
    63,
    64,
    65,
    4097,
    4194303,
    4194304,
    4194305,
  ]) {
    for (int mode = 0; mode <= 2; mode++) {
      final want = oracle(n, 9, mode);
      final r = Process.runSync(path, ['$n', '9', '$mode']);
      if (r.exitCode != 0 || r.stdout != want || r.stderr != '') {
        throw StateError('$path $n mode=$mode');
      }
      count++;
    }
  }
  return count;
}

void time(String name, String tag, String before, String after) {
  for (final (n, times, mode) in [
    if (tag == 'leaf-0') ...[(33, 8321039, 1), (47, 7128773, 0)],
    (4240047, 433, 0),
    if (tag == 'leaf-0') ...[(8457269, 397, 1), (8457269, 397, 2)],
  ]) {
    final argv = ['$n', '$times', '$mode'];
    final expected = ExpectedOutput(oracle(n, times, mode));
    final run = '$name-$tag-$n-$times-$mode';
    print(run);
    compareExecutables(
      run,
      before,
      after,
      argv,
      expected,
      Directory('${here.path}/out')..createSync(),
      nativeTimer: timerFor(true),
      work: n * times,
    );
  }
}
