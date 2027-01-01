import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dartc/compiler.dart' show CompileOptions, hostTarget;
import 'package:dartc_assets/dartc_assets.dart';
import 'package:dartc_command/dartc_command.dart';
import 'package:dartc_hooks/dartc_hooks.dart';
import 'package:dartc_hooks/src/protocol.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

/// A hook that bundles a library file and tells its dependents a symbol.
const _bundles = r'''
import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

import '../tool/symbol.dart';

void main(List<String> arguments) => build(arguments, (input, output) async {
  output.assets.code.add(CodeAsset(
    package: input.packageName,
    name: 'b.dart',
    linkMode: DynamicLoadingBundled(),
    file: input.packageRoot.resolve(
      '${input.config.code.targetOS}_${input.config.code.targetArchitecture}.so',
    ),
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

/// A hook that bundles a file by the name that the workspace gives.
const _configured = '''
import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

void main(List<String> arguments) => build(arguments, (input, output) async {
  final [name, file] = input.userDefines['names'] as List;
  output.assets.code.add(CodeAsset(
    package: input.packageName,
    name: name as String,
    linkMode: DynamicLoadingBundled(),
    file: input.userDefines.baseUri(['names'])!.resolve('configured/\$file'),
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

/// Gives each package of the graph the version that [choose] makes of its name
/// and version, or none.
void _setVersions(String? Function(String name, String? known) choose) {
  final graph = File('${work.path}/.dart_tool/package_graph.json');
  final contents = jsonDecode(graph.readAsStringSync()) as Map<String, Object?>;
  for (final package
      in (contents['packages'] as List).cast<Map<String, Object?>>()) {
    final version = choose(
      package['name'] as String,
      package.remove('version') as String?,
    );
    if (version != null) package['version'] = version;
  }
  graph.writeAsStringSync(jsonEncode(contents));
}

/// Writes a workspace whose `app` depends on [hooks], by package name, each
/// on the packages before it, as pub would resolve it. With [forTests], it is a
/// dev dependency.
Future<void> _workspace(
  Map<String, String> hooks, {
  bool forTests = false,
}) async {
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
    for (final target in ['linux_x64', 'linux_arm64', 'macos_arm64']) {
      File('${root.path}/$target.so').writeAsStringSync(target);
    }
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
          'dependencies': [if (!forTests) names.last],
          'devDependencies': [if (forTests) names.last],
        },
      ],
    }),
  );
}

/// The packages whose hooks the last [_run] compiled.
var _compiled = <String>[];

/// Compiles the program of hooks as the command does, and gives the files that
/// each hook reaches.
Future<Map<String, List<String>>> _compile(
  String source,
  String packages,
  String output,
) async {
  final files = <String, List<String>>{};
  await _build(source, packages, output, files);
  _compiled = [
    for (final hook in files.keys) hook.split('/').reversed.elementAt(2),
  ];
  return files;
}

final _libraries = StandardLibraries.read(
  Directory.current.uri.resolve('../../'),
);

/// Builds the program at [source] and records in [files] what each library that
/// it imports reaches.
Future<void> _build(
  String source,
  String packages,
  String output, [
  Map<String, List<String>>? files,
]) async {
  final image = await buildExecutable(
    source,
    _libraries,
    CompileOptions(target: hostTarget!, optimize: false),
    packages: packages,
    sources: files,
  );
  await writeExecutable(image.stream, output);
}

Future<HookAssets> _run({
  Map<String, CodeSupply> given = const {},
  int? threads,
  String target = 'linux_x64',
  bool isTest = false,
}) {
  _compiled = [];
  return runBuildHooks(
    '${work.path}/main.dart',
    target,
    given,
    _compile,
    threads: threads,
    isTest: isTest,
  );
}

void main() {
  setUp(() {
    work = Directory.systemTemp.createTempSync('dartc_hooks_');
  });
  tearDown(() => work.deleteSync(recursive: true));
  _reuse();
  _configurations();
  _compilers();
  _outputs();
  _versions();
  _refusals();
}

Matcher _file(String name) =>
    isA<LibraryFile>().having((file) => file.name, 'name', name);

Matcher _refuses(String message) => throwsA(
  isA<AssetFailure>().having(
    (failure) => failure.message,
    'message',
    contains(message),
  ),
);

void _reuse() {
  test('hooks run in order, pass metadata and are kept', () async {
    await _workspace({'bundles': _bundles, 'reads': _reads});
    final first = await _run();
    expect(_compiled, ['bundles', 'reads']);
    expect(first.report, [
      'build hook of bundles: ran',
      'build hook of reads: ran',
    ]);
    expect(first.supplies, {
      'package:bundles/b.dart': _file('linux_x64.so'),
      'package:reads/getpid': isA<InProcess>(),
    });

    final second = await _run();
    expect(_compiled, isEmpty);
    expect(second.report, [
      'build hook of bundles: reused its last output',
      'build hook of reads: reused its last output',
    ]);

    // A file that the hook imports from outside lib/ and hook/. The other
    // hook is compiled with it, but still gives the same.
    File('${work.path}/bundles/tool/symbol.dart')
        .writeAsStringSync("const symbol = 'getpid'; // Changed.\n");
    final third = await _run();
    expect(_compiled, ['bundles', 'reads']);
    expect(third.report, [
      'build hook of bundles: ran',
      'build hook of reads: reused its last output',
    ]);

    File('${work.path}/reads/config.txt').writeAsStringSync('2');
    final fourth = await _run(
      given: {'package:reads/getpid': SystemLibrary('libc')},
    );
    expect(_compiled, isEmpty);
    expect(fourth.report, [
      'build hook of bundles: reused its last output',
      'build hook of reads: ran',
      'package:reads/getpid: --asset replaces the build hook of reads',
    ]);
    expect(fourth.supplies['package:reads/getpid'], isA<SystemLibrary>());
    for (final threads in [1, 4]) {
      await _run(threads: threads);
      expect(_compiled, ['bundles', 'reads']);
    }
  });

  test('a hook runs for each target, and is compiled once', () async {
    await _workspace({'bundles': _bundles});
    for (final (target, report) in [
      ('linux_x64', 'ran'),
      ('macos_arm64', 'ran'),
      ('linux_arm64', 'ran'),
      ('macos_arm64', 'reused its last output'),
      ('linux_x64', 'reused its last output'),
    ]) {
      final assets = await _run(target: target);
      expect(assets.report, ['build hook of bundles: $report']);
      expect(assets.supplies['package:bundles/b.dart'], _file('$target.so'));
      expect(
        _compiled,
        target == 'linux_x64' && report == 'ran' ? ['bundles'] : isEmpty,
      );
    }
  });
}

void _configurations() {
  test('what tells of the packages is known before it is read', () async {
    await _workspace({'bundles': _bundles});
    final tool = '${work.path}/.dart_tool';
    for (final name in ['package_graph.json', 'package_config.json']) {
      File('$tool/$name').deleteSync();
      final files = <String>{};
      await expectLater(
        runBuildHooks(
          '${work.path}/main.dart',
          'linux_x64',
          const {},
          _compile,
          files: files,
        ),
        throwsException,
      );
      expect(files, contains('$tool/$name'));
    }
  });

  test('only tests need the hooks of dev dependencies', () async {
    await _workspace({'bundles': _bundles}, forTests: true);
    expect((await _run()).supplies, isEmpty);
    expect(_compiled, isEmpty);
    expect((await _run(isTest: true)).supplies, isNotEmpty);
    expect(_compiled, ['bundles']);
  });

  test('the workspace configures a hook', () async {
    await _workspace({'configured': _configured});
    final pubspec = File('${work.path}/pubspec.yaml');
    for (final (name, report) in [
      ('one', 'ran'),
      ('one', 'reused its last output'),
      ('two', 'ran'),
    ]) {
      pubspec.writeAsStringSync('''
name: app
hooks:
  user_defines:
    configured:
      names: [$name, config.txt]
''');
      final assets = await _run();
      expect(assets.report, ['build hook of configured: $report']);
      expect(assets.supplies, {
        'package:configured/$name': _file('config.txt'),
      });
    }
    for (final (defines, told) in [
      ('&names [one]', '4: Not supported yet: anchors and aliases.'),
      ('one', ' The user_defines of configured are not a mapping.'),
    ]) {
      pubspec.writeAsStringSync(
        'name: app\nhooks:\n  user_defines:\n    configured: $defines\n',
      );
      await expectLater(_run(), _refuses('${pubspec.path}:$told'));
    }
  });

  test('only the packages that a hook reaches compile it again', () async {
    await _workspace({'bundles': _bundles});
    await _run();
    final file = File('${work.path}/.dart_tool/package_config.json');
    final config = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    final packages = (config['packages'] as List).cast<Map<String, Object?>>();
    void write() => file.writeAsStringSync(jsonEncode(config));

    packages.add({'name': 'other', 'rootUri': '../other/'});
    write();
    expect((await _run()).report, [
      'build hook of bundles: reused its last output',
    ]);
    expect(_compiled, isEmpty);

    packages.firstWhere(
      (package) => package['name'] == 'hooks',
    )['languageVersion'] = '3.12';
    write();
    expect((await _run()).report, ['build hook of bundles: ran']);
    expect(_compiled, ['bundles']);
  });
}

void _compilers() {
  // What builds a hook is up to the compiler.
  test('a compiler that has changed compiles the hook again', () async {
    await _workspace({'fails': _fails});
    final script = File('${work.path}/compiler.dart')
      ..writeAsStringSync(r'''
import 'dart:io';

import 'package:dartc_assets/dartc_assets.dart';
import 'package:dartc_hooks/dartc_hooks.dart';

Future<void> main(List<String> args) async {
  try {
    await runBuildHooks(args.single, 'linux_x64', {}, (_, _, output) async {
      print('compiled');
      File(output).writeAsStringSync('#!/bin/sh\nexit 3\n');
      Process.runSync('chmod', ['+x', output]);
      final hook = File(args.single).parent.uri.resolve('fails/hook/build.dart');
      return {hook.toFilePath(): [hook.toFilePath()]};
    });
  } on AssetFailure catch (failure) {
    print(failure.message.split('\n').first);
  }
}
''');
    final compiler = File('${work.path}/compiler');
    final packages = (await Isolate.packageConfig)!.toFilePath();
    await _build(script.path, packages, compiler.path);
    Future<String> run() async {
      final result = await Process.run(compiler.path, [
        '${work.path}/main.dart',
      ]);
      expect(result.stderr, isEmpty);
      return result.stdout as String;
    }

    const failed = 'The build hook of fails failed with exit code 3:\n';
    expect(await run(), 'compiled\n$failed');
    expect(await run(), failed);
    compiler.setLastModifiedSync(DateTime(2000));
    expect(await run(), 'compiled\n$failed');
  });
}

void _outputs() {
  test('an output that breaks the protocol is refused', () {
    Object output(String id, Object mode, [String? file]) => {
      'status': 'success',
      'assets': [
        {
          'type': 'code_assets/code',
          'encoding': {'id': id, 'link_mode': mode, 'file': ?file},
        },
      ],
    };
    const process = {'type': 'dynamic_loading_process'};
    const bundled = {'type': 'dynamic_loading_bundle'};
    for (final (json, told) in [
      (<Object>[], 'status is not as the protocol of hooks tells.'),
      (
        {
          'status': 'failure',
          'failure_details': {'type': 'infra'},
        },
        'The build hook of a failed: infra.',
      ),
      (
        {
          'status': 'success',
          'assets_for_linking': {'a': <Object>[]},
        },
        'it has assets for link hooks, which are not run.',
      ),
      (
        {
          'status': 'success',
          'assets': [
            {'type': 'b/c', 'encoding': <String, Object>{}},
          ],
        },
        'an asset has the type "b/c".',
      ),
      (output('package:b/c', process), 'does not start with "package:a/".'),
      (output('package:a/c', 'static'), 'type is not as the protocol'),
      (output('package:a/c', bundled), 'file is not as the protocol'),
      (output('package:a/c', bundled, 'c.so'), 'has a relative path, c.so.'),
      (
        output('package:a/c', bundled, '${work.path}/c.so'),
        'does not exist: ${work.path}/c.so.',
      ),
    ]) {
      expect(() => readOutput('a', json), _refuses(told));
    }
  });

  test('an option can replace what dartc cannot place', () async {
    await _workspace({
      'other': _bundles.replaceFirst('DynamicLoadingBundled', 'StaticLinking'),
    });
    final assets = await _run(
      given: {'package:other/b.dart': const InProcess()},
    );
    expect(assets.report.last, contains('--asset replaces the build hook'));
    expect(assets.supplies.values.single, isA<InProcess>());
  });
}

void _versions() {
  for (final (version, uses) in [
    ('3.1.0', 'hooks 3.1.0'),
    (null, 'no known version of hooks'),
  ]) {
    test('a hook with $uses is refused', () async {
      await _workspace({'fails': _fails});
      _setVersions((name, known) => name == 'hooks' ? version : known);
      await expectLater(
        _run(),
        throwsA(
          isA<AssetFailure>().having(
            (failure) => failure.message,
            'message',
            'fails has a build hook and uses $uses; '
                'this dartc runs hooks 2.x.',
          ),
        ),
      );
      expect(_compiled, isEmpty);
    });
  }

  test('packages without a version are fine', () async {
    await _workspace({'fails': _fails});
    _setVersions((name, known) => name == 'hooks' ? known : null);
    await expectLater(
      _run(),
      throwsA(
        isA<AssetFailure>().having(
          (failure) => failure.message,
          'message',
          startsWith('The build hook of fails failed with exit code 1:'),
        ),
      ),
    );
    File('${work.path}/fails/hook/build.dart').deleteSync();
    _setVersions((_, _) => null);
    expect((await _run()).supplies, isEmpty);
  });
}

void _refusals() {
  test('what dartc cannot place is refused', () async {
    for (final (mode, told) in [
      (
        'LookupInExecutable',
        'other: Not supported yet: LookupInExecutable for package:other/b.dart.',
      ),
    ]) {
      await _workspace({
        'other': _bundles.replaceFirst('DynamicLoadingBundled', mode),
      });
      await expectLater(
        _run(),
        throwsA(
          isA<AssetFailure>().having(
            (failure) => failure.message,
            'message',
            contains(told),
          ),
        ),
      );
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
          'No .dart_tool/package_config.json; run dartc install.',
        ),
      ),
    );
  });
}
