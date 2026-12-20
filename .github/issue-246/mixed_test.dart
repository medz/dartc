import 'dart:io';

import 'package:test/test.dart';

import '../../bench/compare.dart' show referenceSources;
import '../../test/support/compile.dart';
import 'observe.dart' show hash, host, observe, results;

const cases = {
  'state': ('run', 'step', '67107696363949\n6896884\n'),
  'collect': ('run', 'push', '127998941000506\n'),
  'workers': ('together', 'observe', '24000307\n'),
};

void main() {
  final files = referenceSources('bench/native/mixed_calls.md', results);
  for (final entry in cases.entries) {
    final name = entry.key;
    final (from, to, answer) = entry.value;
    final policies = name == 'workers' ? ['0', 'auto', '1,none'] : ['0'];
    for (final policy in policies) {
      test('$name on $host requires $from to call $to under $policy', () async {
        final path = files('$name.dart');
        final binary = '${results.path}/$name-$policy';
        final cli = [
          'build/dartc',
          path,
          '--parallel=$policy',
          '--report-backend',
        ];
        final mixed = observe([...cli, '-o', binary]);
        expect(mixed.code, 0, reason: mixed.err);
        expect(mixed.out, startsWith('backend=mixed target=$host\n'));
        final strict = observe([...cli, '--only-ssa', '-o', '$binary-strict']);
        expect(strict.code, 1, reason: strict.err);
        expect(strict.err, contains('Not supported yet:'));
        expect(File('$binary-strict').existsSync(), isFalse);
        print('$cli ${mixed.out}strict=${strict.code} ${strict.err}');
        final backed = await buildMixed(
          path,
          {from, if (name == 'workers') 'mix'},
          callsToLegacy: {(from, to)},
          options: CompileOptions(
            target: target,
            parallel: Parallelism.tryParse(policy)!,
          ),
        );
        expect(hash(binary), hash(backed));
        final r = observe([binary, ...List.filled(11, 'x')]);
        expect(r.code, 0);
        expect(r.out, answer);
        expect(r.err, isEmpty);
        print(
          '$name $policy input=${hash(path)} CLI=${hash(binary)} API=${hash(backed)} $from -> $to exit=${r.code}\n$answer',
        );
      });
    }
  }
}
