@Tags(['native'])
@Timeout.factor(8)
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

  Future<String> built(String source, int threads, List<String> flags) async {
    final path = '${work.path}/$threads/program.exe';
    final result = await command([
      'build',
      'test/$source.dart',
      ...['--threads=$threads', '--no-hooks', ...flags],
      ...['-o', path],
    ]);
    expect(result.code, 0, reason: result.errors);
    return path;
  }

  test('a code asset is loaded and called in order', () async {
    final library = '${work.path}/libadd.bin';
    final made = await command([
      'build',
      'test/assets/add.dart',
      ...['--emit', 'shared', '-o', library],
    ]);
    expect(made.code, 0, reason: made.errors);
    for (final threads in [1, 2]) {
      final asset = ['--asset', 'package:example/add=$library'];
      final program = await built('parallel/assets', threads, asset);
      await observe(
        program,
        '[$sum, 99, $sum, 198, 0]\n',
        args: ['$n'],
        serial: threads == 1,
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
    for (final threads in [1, 2]) {
      final log = File('${root.path}/log')..writeAsStringSync('');
      final program = await built('parallel/hook', threads, []);
      final config = ['--config=${input.path}'];
      await observe(program, '', args: config, serial: threads == 1);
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
