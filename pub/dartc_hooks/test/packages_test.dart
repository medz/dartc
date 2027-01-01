import 'dart:io';

import 'package:dartc_hooks/dartc_hooks.dart';
import 'package:test/test.dart';

void main() {
  test('what tells of the packages is known before it is read', () async {
    final work = Directory.systemTemp.createTempSync('dartc_hooks_');
    addTearDown(() => work.deleteSync(recursive: true));
    File('${work.path}/pubspec.yaml').writeAsStringSync('name: app\n');
    final config = File.fromUri(
      work.uri.resolve('.dart_tool/package_config.json'),
    );
    Future<Set<String>> filesOfFailure() async {
      final files = <String>{};
      await expectLater(
        runBuildHooks(
          '${work.path}/main.dart',
          'linux_x64',
          const {},
          (_, _, _) => throw UnimplementedError(),
          files: files,
        ),
        throwsException,
      );
      return files;
    }

    expect(await filesOfFailure(), contains(config.path));
    config
      ..createSync(recursive: true)
      ..writeAsStringSync('''
{"packages": [{"name": "app", "rootUri": "../"}]}
''');
    final graph = File.fromUri(config.uri.resolve('package_graph.json'));
    expect(await filesOfFailure(), contains(graph.path));
  });
}
