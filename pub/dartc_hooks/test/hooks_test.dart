import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dartc_assets/dartc_assets.dart';
import 'package:dartc_hooks/dartc_hooks.dart';
import 'package:test/test.dart';

/// A hook that bundles a library file and tells its dependents a symbol.
const _bundles = '''
import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

import '../tool/symbol.dart';

void main(List<String> arguments) => build(arguments, (input, output) async {
  output.assets.code.add(CodeAsset(
    package: input.packageName,
    name: 'b.dart',
    linkMode: DynamicLoadingBundled(),
    file: input.packageRoot.resolve('libb.so'),
  ));
  output.metadata['symbol'] = symbol;
});
''';

/// A hook that supplies from the process the symbol its dependency tells,
/// and depends on a file.
const _reads = '''
import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

void main(List<String> arguments) => build(arguments, (input, output) async {
  output.dependencies.add(input.packageRoot.resolve('config.txt'));
  output.assets.code.add(CodeAsset(
    package: input.packageName,
    name: input.metadata['bundles']['symbol'] as String,
    linkMode: LookupInProcess(),
  ));
});
''';

const _fails = '''
import 'dart:io';

void main() {
  stderr.writeln('no compiler');
  exitCode = 1;
}
''';

late Directory work;

/// Writes a workspace whose `app` depends on [hooks], by package name, each
/// on the packages before it, as pub would resolve it.
Future<void> _workspace(Map<String, String> hooks) async {
  final resolved = (await Isolate.packageConfig)!;
  final config = jsonDecode(
    File.fromUri(resolved).readAsStringSync(),
  ) as Map<String, Object?>;
  final graph = jsonDecode(
    File.fromUri(resolved.resolve('package_graph.json')).readAsStringSync(),
  ) as Map<String, Object?>;
  final names = hooks.keys.toList();
  for (final name in names) {
    final root = Directory('${work.path}/$name')..createSync();
    File('${root.path}/hook/build.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync(hooks[name]!);
    File('${root.path}/libb.so').writeAsStringSync('b');
    File('${root.path}/tool/symbol.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync("const symbol = 'getpid';\n");
    File('${root.path}/config.txt').writeAsStringSync('1');
  }
  File('${work.path}/pubspec.yaml').writeAsStringSync('name: app\n');
  File('${work.path}/main.dart').writeAsStringSync('void main() {}\n');
  final tool = Directory('${work.path}/.dart_tool')..createSync();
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
        for (final name in ['app', ...names])
          {
            'name': name,
            'rootUri': name == 'app' ? '../' : '../$name/',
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
        ...(graph['packages'] as List),
        for (final (index, name) in names.indexed)
          {
            'name': name,
            'version': '1.0.0',
            'dependencies': [
              'code_assets',
              'hooks',
              if (index > 0) names[index - 1],
            ],
          },
        {
          'name': 'app',
          'version': '1.0.0',
          'dependencies': [names.last],
        },
      ],
    }),
  );
}

/// The packages whose hooks the last [_run] compiled.
var _compiled = <String>[];

/// Compiles a hook with the official `dart`, as dartc's command does with
/// itself, and gives the files it read.
Future<Iterable<String>> _compile(
  String source,
  String packages,
  String output,
) async {
  _compiled.add(source.split('/').reversed.elementAt(2));
  final result = await Process.run(Platform.resolvedExecutable, [
    'compile',
    'exe',
    '--packages=$packages',
    '--depfile=$output.d',
    '-o',
    output,
    source,
  ]);
  if (result.exitCode != 0) {
    throw ProcessException('dart', [], '${result.stderr}');
  }
  final depfile = File('$output.d').readAsStringSync();
  return depfile.substring(depfile.indexOf(': ') + 2).trim().split(' ');
}

Future<HookAssets> _run({
  Map<String, CodeSupply> given = const {},
  String parallel = '0',
}) {
  _compiled = [];
  return runBuildHooks(
    '${work.path}/main.dart',
    'linux_x64',
    given,
    _compile,
    parallel: parallel,
  );
}

void main() {
  setUp(() {
    work = Directory.systemTemp.createTempSync('dartc_hooks_');
  });
  tearDown(() => work.deleteSync(recursive: true));

  test('hooks run in order, pass metadata and are kept', () async {
    await _workspace({'bundles': _bundles, 'reads': _reads});
    final first = await _run();
    expect(_compiled, ['bundles', 'reads']);
    expect(first.report, [
      'build hook of bundles: ran',
      'build hook of reads: ran',
    ]);
    expect(
      {
        for (final MapEntry(:key, :value) in first.supplies.entries)
          key: value.placement,
      },
      {
        'package:bundles/b.dart': 'bundled:lib/libb.so',
        'package:reads/getpid': 'process',
      },
    );

    final second = await _run();
    expect(_compiled, isEmpty);
    expect(second.report, [
      'build hook of bundles: reused its last output',
      'build hook of reads: reused its last output',
    ]);

    File('${work.path}/reads/config.txt').writeAsStringSync('2');
    // A file that the hook imports from outside lib/ and hook/.
    File('${work.path}/bundles/tool/symbol.dart')
        .writeAsStringSync("const symbol = 'getpid'; // Changed.\n");
    final third = await _run(
      given: {'package:reads/getpid': SystemLibrary('libc')},
    );
    expect(_compiled, ['bundles']);
    expect(third.report, [
      'build hook of bundles: ran',
      'build hook of reads: ran',
      'package:reads/getpid: --asset replaces the build hook of reads',
    ]);
    expect(third.supplies['package:reads/getpid']!.placement, 'system:libc');
    for (final policy in ['auto', '1,4']) {
      await _run(parallel: policy);
      expect(_compiled, ['bundles', 'reads']);
    }
  });

  test('a failing hook is reported with what it wrote', () async {
    await _workspace({'fails': _fails});
    await expectLater(
      _run(),
      throwsA(
        isA<AssetFailure>().having(
          (failure) => failure.message,
          'message',
          'The build hook of fails failed with exit code 1:\nno compiler\n',
        ),
      ),
    );
  });

  test('a package that pub has not resolved is refused', () async {
    File('${work.path}/pubspec.yaml').writeAsStringSync('name: app\n');
    await expectLater(
      _run(),
      throwsA(
        isA<AssetFailure>().having(
          (failure) => failure.message,
          'message',
          'No .dart_tool/package_config.json; run dart pub get.',
        ),
      ),
    );
  });
}
