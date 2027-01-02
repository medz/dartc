@Tags(['native'])
@Timeout.factor(8)
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';
import 'support/official.dart';

/// Programs whose dependencies have build hooks, which dartc compiles for this
/// machine and tells the target of the program.
void main() {
  late Directory work;
  setUp(() => work = Directory.systemTemp.createTempSync('dartc-hooks-'));
  tearDown(() => work.deleteSync(recursive: true));

  /// Resolves an app at [work] that depends on the package at [path], and gives
  /// its main library with [body].
  Future<String> app(String package, String path, String body) async {
    File('${work.path}/pubspec.yaml').writeAsStringSync('''
name: app
environment:
  sdk: ^3.14.0
dependencies:
  $package:
    path: ${jsonEncode(path)}
''');
    final pub = await Process.run(officialDart, [
      'pub',
      'get',
      '--offline',
    ], workingDirectory: work.path);
    expect(pub.exitCode, 0, reason: '${pub.stderr}');
    final main = File('${work.path}/main.dart')
      ..writeAsStringSync('''
import 'package:$package/$package.dart';

void main() => print($body);
''');
    return main.path;
  }

  /// Builds [main] and gives what the command tells.
  Future<List<String>> buildApp(
    String main,
    String output,
    Target target, [
    List<String> flags = const [],
  ]) async {
    final built = await command([
      'build',
      main,
      ...['--target', target.label],
      ...flags,
      '--report-assets',
      ...['-o', output],
    ]);
    expect(built.code, 0, reason: built.errors);
    return const LineSplitter().convert(built.output);
  }

  test('a hook that runs the C compiler of the system is kept', () async {
    final path = Directory('test/hooks/c_add').absolute.path;
    final main = await app('c_add', path, 'add(2, 3)');
    final program = '${work.path}/out/program';
    for (final hook in ['ran', 'reused its last output']) {
      final report = await buildApp(main, program, target, []);
      expect(report.first, 'build hook of c_add: $hook');
      final name = Platform.isWindows ? 'add.dll' : 'libadd.';
      expect(report[1], startsWith('package:c_add/c_add.dart: lib/$name'));
      expect(report, hasLength(2));
      await expectRuns(program, output: '5\n');
    }
  });

  test('a hook supplies the library that is made for the target', () async {
    final package = Directory('${work.path}/prebuilt');
    for (final file in [
      'pubspec.yaml',
      'lib/prebuilt.dart',
      'hook/build.dart',
    ]) {
      File('${package.path}/$file')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          File('test/hooks/prebuilt/$file').readAsStringSync(),
        );
    }
    final targets = Target.values.where((target) => target.makes(null));
    final libraries = <Target, List<int>>{};
    for (final target in targets) {
      final library = File('${package.path}/native/${target.label}/add.bin')
        ..createSync(recursive: true);
      final built = await command([
        'build',
        'test/assets/add.dart',
        ...['--emit', 'shared', '--target', target.label, '-o', library.path],
      ]);
      expect(built.code, 0, reason: built.errors);
      libraries[target] = library.readAsBytesSync();
    }
    final main = await app('prebuilt', package.path, 'abs(-42) + abs(-42)');
    for (final to in targets) {
      final out = '${work.path}/${to.label}';
      for (final hook in ['ran', 'reused its last output']) {
        final report = await buildApp(main, '$out/program', to);
        expect(report.first, 'build hook of prebuilt: $hook');
      }
      expect(File('$out/lib/add.bin').readAsBytesSync(), libraries[to]);
    }
    // The process alone would give 84.
    await expectRuns('${work.path}/${target.label}/program', output: '384\n');
  });
}
