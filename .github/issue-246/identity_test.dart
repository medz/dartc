import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../../bench/run.dart' show BenchmarkProgram, benchmarkPrograms;
import '../../test/support/compile.dart';
import 'applications.dart'
    show entries, fresh, identify, inputs, record, contract;
import 'observe.dart' show hash, host, image, observe, results;
import 'sections.dart';

const parser = 'package:args/src/parser.dart';
const paragraph = 'package:markdown/src/block_syntaxes/paragraph_syntax.dart';

Future<void> checkMixed(BenchmarkProgram p, String cli) async {
  final required = {
    (library: parser, name: '_isLetterOrDigit'),
    (library: parser, name: '_isLetterDigitHyphenOrUnderscore'),
    if (p.name == 'markdown')
      (library: paragraph, name: 'ParagraphSyntax.canParse'),
  };
  final built = await buildMixed(
    p.entry.path,
    {},
    services: required,
    options: CompileOptions(target: target),
  );
  final api = '$cli-api', jit = '$cli-jit';
  File(built).copySync(api);
  final response = await command([p.entry.path, '--report-backend', '-o', jit]);
  expect(response.code, 0, reason: response.errors);
  expect(response.output, startsWith('backend=mixed target=$host\n'));
  final artifacts = <String, Map<String, Object>>{};
  for (final (entry, path) in [
    ('native', cli),
    ('api', api),
    ('command', jit),
  ]) {
    final metadata = image(path);
    final text = sha256.convert(codeSection(path)).toString();
    final run = observe([path, ...p.args]);
    expect(run.code, 0);
    expect(contract(p).accepts(run.out), isTrue);
    artifacts[entry] = {
      ...metadata,
      'text_sha256': text,
      'exit': run.code,
      'stdout': contract(p).hash,
      'stderr': run.err,
    };
  }
  record(inputs, {
    'mixed': p.name,
    'required': [for (final d in required) '${d.library}#${d.name}'],
    'artifacts': artifacts,
    'sameFile': hash(api) == hash(cli),
  });
  print(
    '${p.name} $required API=${hash(api)} JIT=${hash(jit)} AOT=${hash(cli)}',
  );
  expect(hash(api), hash(jit));
  expect(artifacts['api']!['text_sha256'], artifacts['native']!['text_sha256']);
}

void main() {
  final apps = benchmarkPrograms(Directory('bench').absolute.uri, entries);
  for (final p in [
    (
      name: 'hello',
      entry: File('build/control/hello.dart').absolute,
      args: <String>[],
    ),
    ...apps,
  ]) {
    final name = p.name;
    test('$host reproduces $name', () async {
      identify(p);
      final scratch = Directory('build/reproduce/$name').absolute
        ..createSync(recursive: true);
      final output = '${results.path}/$name';
      final cli = fresh(p, 'dartc', 0, scratch, retain: output);
      expect(cli, hash(output));
      final strict = fresh(p, 'strict', 0, scratch);
      if ({'markdown', 'dart_style'}.contains(name)) {
        expect(strict, isNull);
        await checkMixed(p, output);
      } else {
        expect(strict, cli);
      }
    }, timeout: const Timeout(Duration(minutes: 8)));
  }
}
