import 'dart:io';

import 'package:dartc_compiler/native.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

/// Whether to let the compiler compile itself, which takes many minutes and
/// gigabytes of memory.
final _compilesItself =
    Platform.environment['DARTC_SELF_HOSTING']?.isNotEmpty ?? false;

void _build(String output, {String? compiler}) {
  final built = Process.runSync(Platform.resolvedExecutable, [
    'tool/build.dart',
    if (compiler != null) '--with=$compiler',
    output,
  ]);
  expect((built.exitCode, built.stderr), (0, ''));
}

void main() {
  test('only the checkout SDK loader resolves a package URI', () {
    final using = [
      for (final file in Directory('src/lib').listSync(recursive: true))
        if (file is File &&
            file.path.endsWith('.dart') &&
            file.readAsStringSync().contains('Isolate.resolvePackageUri('))
          file.path,
    ];
    expect(using, ['src/lib/src/driver/packaged.dart']);
  });

  test('the compiler is one program that needs no other files', () async {
    final directory = writeSources({
      'main.dart': r'''
        import 'dart:io';
        String read(String key) => String.fromEnvironment(key);
        void main(List<String> args) {
          print(Platform.operatingSystem);
          print(const String.fromEnvironment('setting'));
          print(read(args.single));
        }
      ''',
    });
    final path = directory.path;
    _build('$path/bin/dartc');
    const value = r"雪🙂'$\=";
    for (final host in Host.all) {
      final compiled = Process.runSync(
        '$path/bin/dartc',
        [
          '--target=${host.target.label}',
          '-Dsetting=$value',
          'main.dart',
          '-o',
          'main',
        ],
        workingDirectory: path,
        environment: const {'PATH': '/usr/bin:/bin'},
        includeParentEnvironment: false,
      );
      expect((compiled.exitCode, compiled.stderr), (0, ''));
      final result = await host.run('$path/main', arguments: ['setting']);
      expect(result, (
        code: 0,
        output: '${host.target.system.name}\n$value\n$value\n',
        errors: '',
      ));
    }
  }, timeout: const Timeout.factor(6));

  test(
    'the compiler that it compiled is as good',
    () {
      final path = writeSources({}).path;
      final [first, second, third] = [
        for (final name in ['first', 'second', 'third']) '$path/$name',
      ];
      _build(first);
      _build(second, compiler: first);
      // Programs are the same for all systems.
      final programs = Directory('test/programs/syntax').listSync();
      for (final program in programs.whereType<File>()) {
        for (final target in Target.values) {
          List<int> compile(String compiler) {
            final result = Process.runSync(compiler, [
              program.path,
              '--target=${target.label.replaceAll('_', '-')}',
              '-o',
              '$path/program',
            ]);
            expect((result.exitCode, result.stderr), (0, ''));
            return File('$path/program').readAsBytesSync();
          }

          expect(
            compile(second),
            compile(first),
            reason: '${program.path} for $target',
          );
        }
      }
      _build(third, compiler: second);
      expect(File(third).readAsBytesSync(), File(second).readAsBytesSync());
    },
    timeout: const Timeout(Duration(minutes: 30)),
    skip: !_compilesItself,
  );
}
