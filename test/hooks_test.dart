library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  late Directory work;
  setUp(() => work = Directory.systemTemp.createTempSync('dartc-hooks-'));
  tearDown(() => work.deleteSync(recursive: true));

  test("a dependency's build hook supplies its library, and is kept", () async {
    final package = Directory('${work.path}/c_add');
    for (final file in Directory(
      'test/hooks/c_add',
    ).listSync(recursive: true).whereType<File>()) {
      final to = File(
        '${package.path}/${file.path.substring('test/hooks/c_add/'.length)}',
      );
      to.parent.createSync(recursive: true);
      file.copySync(to.path);
    }
    await _resolve(work, {
      'app': ('../', ['c_add']),
      'c_add': ('../c_add/', ['hooks', 'native_toolchain_c']),
    });
    final main = '${work.path}/main.dart';
    File(main).writeAsStringSync('''
import 'package:c_add/c_add.dart';

void main() => print(add(2, 3));
''');
    final out = Directory('${work.path}/out')..createSync();
    final program = '${out.path}/program';
    for (final told in ['ran', 'reused its last output']) {
      final built = await command([
        main,
        '--parallel',
        '--report-assets',
        '-o',
        program,
      ], checkOptions: (options) => expect(options.parallel, Parallelism.auto));
      expect(built.code, 0, reason: built.errors);
      expect(built.output, startsWith('build hook of c_add: $told\n'));
    }
    final run = await Process.run(program, const []);
    expect((run.exitCode, run.stdout), (0, '5\n'), reason: '${run.stderr}');
  }, tags: 'native');
}

/// Writes what pub would resolve in [workspace] for [packages], given by name
/// with their root, relative to `.dart_tool/`, and dependencies, next to the
/// packages that the tests resolve.
Future<void> _resolve(
  Directory workspace,
  Map<String, (String, List<String>)> packages,
) async {
  final resolved = (await Isolate.packageConfig)!;
  Map<String, Object?> read(Uri uri) =>
      jsonDecode(File.fromUri(uri).readAsStringSync()) as Map<String, Object?>;
  final config = read(resolved);
  final graph = read(resolved.resolve('package_graph.json'));
  File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app\n');
  final tool = Directory('${workspace.path}/.dart_tool')..createSync();
  File('${tool.path}/package_config.json').writeAsStringSync(
    jsonEncode({
      ...config,
      'packages': [
        for (final package
            in (config['packages'] as List).cast<Map<String, Object?>>())
          {
            ...package,
            'rootUri': '${resolved.resolve('${package['rootUri']}')}',
          },
        for (final MapEntry(key: name, value: (root, _)) in packages.entries)
          {
            'name': name,
            'rootUri': root,
            'packageUri': 'lib/',
            'languageVersion': '3.14',
          },
      ],
      'pubCache': '${resolved.resolve('${config['pubCache']}')}',
    }),
  );
  File('${tool.path}/package_graph.json').writeAsStringSync(
    jsonEncode({
      ...graph,
      'packages': [
        ...graph['packages'] as List,
        for (final MapEntry(key: name, value: (_, dependencies))
            in packages.entries)
          {'name': name, 'version': '1.0.0', 'dependencies': dependencies},
      ],
    }),
  );
}
