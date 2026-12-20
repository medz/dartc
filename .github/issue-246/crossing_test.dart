import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../../test/support/compile.dart' hide command;
import 'crossing.dart';
import 'mixed_test.dart' show cases;
import 'native.dart' show command, note;
import 'observe.dart' show hash, host, observe, results;
import 'sections.dart';

Future<String> claim(Program p, String source, String binary) async {
  final (from, to, _) = cases[p.name]!;
  final checked = await buildMixed(
    source,
    {from, if (p.workers) 'mix'},
    callsToLegacy: {(from, to)},
    options: CompileOptions(
      target: target,
      parallel: Parallelism.tryParse(p.policy)!,
    ),
  );
  expect(hash(checked), hash(binary));
  final refused = observe([
    'build/dartc',
    source,
    ...p.options(true),
    '-o',
    '$binary-rejected',
  ]);
  expect(refused.code, 1);
  expect(refused.err, contains('Not supported yet:'));
  expect(File('$binary-rejected').existsSync(), isFalse);
  note({
    'id': p.id,
    'originalStrict': refused.code,
    'stderr': refused.err,
    'from': from,
    'to': to,
    'requiredAPI': hash(checked),
  });
  return hash(checked);
}

void main() {
  for (final mode in ['whole', 'hot', 'small']) {
    for (final p in programs(mode)) {
      test('$host ${p.id} keeps the benchmark entry name', () async {
        final tmp = Directory.systemTemp.createTempSync('mixed-');
        addTearDown(() => tmp.deleteSync(recursive: true));
        final out = Directory('${results.path}/${p.id}')..createSync();
        final file = File('${tmp.resolveSymbolicLinksSync()}/program.dart');
        final body = p.text(tmp);
        for (final strict in [false, true]) {
          final source = strict
              ? body
                    .replaceFirst('do {', '')
                    .replaceFirst('} while (false);', '')
              : body;
          file.writeAsStringSync(source);
          final arm = strict ? 'strict' : 'default';
          final app = '${out.path}/$arm';
          file.copySync('$app.dart');
          final mixed = !strict && p.mixed;
          command([
            'build/dartc',
            file.path,
            ...p.options(strict),
            '-o',
            app,
          ], backend: mixed ? 'mixed' : 'ssa');
          final api = mixed ? await claim(p, file.path, app) : null;
          final text = sha256.convert(codeSection(app)).toString();
          p.verify(app, {
            'arm': arm,
            'source': hash(file.path),
            'text_sha256': text,
            'owner': mixed ? 'mixed' : 'ssa',
            'api': ?api,
          });
          if (strict && !p.mixed) {
            expect(hash('${out.path}/default'), hash(app));
          }
        }
        p.controls(out);
      });
    }
  }
}
