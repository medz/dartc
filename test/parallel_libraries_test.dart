@Tags(['native'])
@Timeout(Duration(minutes: 4))
library;

import 'dart:convert';
import 'dart:io';

import 'package:hooks/hooks.dart';
import 'package:test/test.dart';

import 'support/compile.dart';
import 'support/observer.dart';

/// Loops share work with a helper around the libraries that a program loads and
/// the tools that a build hook runs. What these do stays in order.
void main() {
  // The loops of both programs contribute this.
  const n = 24000000, sum = 1954913424;
  late Directory work;
  late Observer observe;

  setUpAll(() async {
    work = Directory.systemTemp.createTempSync('dartc-parallel-');
    addTearDown(() => work.deleteSync(recursive: true));
    observe = await Observer.start(work.path);
  });

  Future<String> built(String source, String policy, List<String> flags) async {
    final path = '${work.path}/$policy/program';
    final result = await command([
      'test/$source.dart',
      ...['--parallel=$policy', '--only-ssa', '--no-hooks', ...flags],
      ...['-o', path],
    ]);
    expect(result.code, 0, reason: result.errors);
    return path;
  }

  test('a code asset is loaded and called in order', () async {
    final library = '${work.path}/libadd.bin';
    final made = await command([
      'test/assets/add.dart',
      ...['--kind', 'shared', '-o', library],
    ]);
    expect(made.code, 0, reason: made.errors);
    for (final policy in ['0', 'auto']) {
      final asset = ['--asset', 'package:example/add=$library'];
      final program = await built('parallel/assets', policy, asset);
      await observe(
        program,
        '[$sum, 99, $sum, 198, 0]\n',
        args: ['$n'],
        serial: policy == '0',
      );
    }
  });

  test('a build hook runs its tools and tells its output in order', () async {
    final root = Directory('${work.path}/package')..createSync();
    File('${root.path}/size').writeAsStringSync('$n');
    final result = File('${root.path}/output.json');
    final builder = BuildInputBuilder()
      ..config.setupBuild(linkingEnabled: false)
      ..setupBuildInput()
      ..setupShared(
        packageRoot: root.uri,
        packageName: 'example',
        outputFile: result.uri,
        outputDirectoryShared: root.uri,
      );
    final input = File('${root.path}/input.json')
      ..writeAsStringSync(jsonEncode(builder.build().json));
    for (final policy in ['0', 'auto']) {
      final log = File('${root.path}/log')..writeAsStringSync('');
      final program = await built('parallel/hook', policy, []);
      final config = ['--config=${input.path}'];
      await observe(program, '', args: config, serial: policy == '0');
      expect(log.readAsStringSync(), 'first\nsecond\n');
      final output = BuildOutput(
        jsonDecode(result.readAsStringSync()) as Map<String, Object?>,
      );
      final told = output.assets.encodedAssetsForBuild.single;
      expect(told.encoding, {'key': 'sum', 'value': sum});
      expect(output.dependencies, [
        for (final line in ['first', 'second']) root.uri.resolve(line),
      ]);
    }
  });
}
