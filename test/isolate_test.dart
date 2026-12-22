@Tags(['native'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  setUpAll(setUpFixtures);

  test('a port receives copies of all that can be sent', () async {
    await expectRuns(await build('test/isolates/messages.dart'));
  });

  test('isolates start, are controlled and end', () async {
    await expectRuns(await build('test/isolates/lives.dart'));
  });

  test('packages are where the configuration says', () async {
    final program = await build('test/isolates/packages.dart');
    final work = Directory.systemTemp.createTempSync('dartc-packages-');
    addTearDown(() => work.deleteSync(recursive: true));
    final config = File('${work.path}/config.json')
      ..writeAsStringSync('''
{
  "configVersion": 2,
  "packages": [
    {"name": "near", "rootUri": "near", "packageUri": "lib/"},
    {"name": "far", "rootUri": "file:///far/"}
  ]
}''');
    Future<List<String>> lines(Map<String, String> environment) async {
      final result = await Process.run(program, [], environment: environment);
      expect(result.stderr, isEmpty);
      return (result.stdout as String).trim().split('\n');
    }

    expect(await lines({'DARTC_PACKAGE_CONFIG': config.path}), [
      '${config.uri}',
      '${work.uri}near/lib/a%20b/c.dart',
      'file:///far/d.dart',
      'null',
      'null',
      'file:///f.dart',
    ]);
    expect(await lines({}), [
      for (var i = 0; i < 5; i++) 'null',
      'file:///f.dart',
    ]);
  });
}
