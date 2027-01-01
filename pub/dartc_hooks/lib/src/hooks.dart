import 'dart:convert';
import 'dart:io';

import 'package:dartc_assets/dartc_assets.dart';
import 'package:dartc_digest/dartc_digest.dart';
import 'package:dartc_packages/dartc_packages.dart'
    show publish, replace, stagedFor;
import 'package:dartc_packages/yaml.dart';

import 'packages.dart';
import 'protocol.dart';

/// Compiles the program at [source], with the packages that [packageConfig]
/// resolves, to an executable for this machine at [executable]. Gives for each
/// library that the program imports, by its file, the files that it reaches.
/// These are all that the executable depends on.
///
/// Throws an [Exception] that tells why if it cannot.
typedef HookCompiler = Future<Map<String, List<String>>> Function(
  String source,
  String packageConfig,
  String executable,
);

/// The code assets of a program, from its packages' build hooks and from
/// `--asset` options.
final class HookAssets(
  /// The supplies, by asset ID.
  final Map<String, CodeSupply> supplies,

  /// A line for each build hook, and for each ID whose option replaces what a
  /// hook supplies.
  final List<String> report,
);

/// Runs the build hooks of the packages that the program at [program]
/// reaches by the [configuration] file or else the nearest around it, with the dev dependencies if it [isTest], for programs for [target], named as `Target.label` names it.
///
/// [compile] builds one program of all the hooks, since most of each is the
/// packages that they share. The workspace's `.dart_tool/dartc/` keeps it while
/// the sources, the compiler and the number of [threads] stay the same.
/// A hook runs again only when its input, one of these for its own sources or a
/// dependency of its last output has changed. A supply in [given] wins over a
/// hook's for the same ID, which the hook may supply in any way.
///
/// Adds to [files] the files and directories that the hooks and what they made
/// depend on, and those that tell of hooks or would be one. What [compile] reads is not there if it fails.
///
/// Throws [AssetFailure] if a hook cannot be compiled, fails, or supplies
/// what dartc cannot place.
Future<HookAssets> runBuildHooks(
  String program,
  String target,
  Map<String, CodeSupply> given,
  HookCompiler compile, {
  String? configuration,
  Set<String>? files,
  int? threads,
  bool isTest = false,
}) async {
  final packages = packagesOf(program, configuration, isTest: isTest);
  if (packages == null) return HookAssets(given, const []);
  final reached = packages.reachedFrom(packages.app).toList();
  files?.addAll(
    [
      packages.config.uri,
      packages.config.uri.resolve('package_graph.json'),
      packages.workspace.resolve('pubspec.yaml'),
      for (final package in reached) _hookOf(packages, package),
    ].map((u) => u.toFilePath()),
  );
  final order = [
    for (final package in reached)
      if (File.fromUri(_hookOf(packages, package)).existsSync()) package,
  ];
  if (order.isEmpty) return HookAssets(given, const []);
  final version = packages.hooksVersion;
  if (version == null || !version.startsWith('$protocolVersion.')) {
    throw AssetFailure(
      '${order.first} has a build hook and uses '
      '${version == null ? 'no known version of hooks' : 'hooks $version'}; '
      'this dartc runs hooks $protocolVersion.x.',
    );
  }
  final hooks = await _Hooks(packages, order, threads).compiled(compile);
  final config = configFor(target), defines = _userDefines(packages);
  final forBuild = <String, List<EncodedAsset>>{};
  final supplies = <String, CodeSupply>{};
  files?.addAll(hooks.files);
  final report = <String>[];
  for (final package in order) {
    final input = _inputFor(packages, package, config, defines[package], {
      for (final dependency in packages.dependencies[package]!)
        dependency: ?forBuild[dependency],
    });
    final (output, ran) = await hooks.run(package, input);
    report.add(
      'build hook of $package: ${ran ? 'ran' : 'reused its last output'}',
    );
    forBuild[package] = output.forBuild;
    files?.addAll(
      [...output.dependencies, ...output.files].map((u) => u.toFilePath()),
    );
    for (final id in [...output.supplies.keys, ...output.refused.keys]) {
      if (given.containsKey(id)) {
        report.add('$id: --asset replaces the build hook of $package');
      } else if (output.refused[id] case final reason?) {
        throw AssetFailure('$package: $reason');
      }
    }
    supplies.addAll(output.supplies);
  }
  return HookAssets({...supplies, ...given}, report);
}

Uri _hookOf(Packages packages, String package) =>
    packages.roots[package]!.resolve('hook/build.dart');

/// The directory where dartc keeps what the hook of [package] makes.
Uri _keptFor(Packages packages, String package) =>
    packages.workspace.resolve('.dart_tool/dartc/hooks/$package/');

/// The `hooks: user_defines:` of the workspace's `pubspec.yaml`, by package.
Map<String, Object?> _userDefines(Packages packages) {
  final pubspec = File.fromUri(packages.workspace.resolve('pubspec.yaml'));
  final text = pubspec.readAsStringSync();
  try {
    final defines = switch (valueInYaml(text, 'hooks')) {
      {'user_defines': final Map<String, Object?> defines} => defines,
      _ => const <String, Object?>{},
    };
    for (final MapEntry(key: package, :value) in defines.entries) {
      if (value is Map || value == null) continue;
      throw AssetFailure(
        '${pubspec.path}: The user_defines of $package are not a mapping.',
      );
    }
    return defines;
  } on FormatException catch (error) {
    final line = '\n'.allMatches(text.substring(0, error.offset)).length + 1;
    throw AssetFailure('${pubspec.path}:$line: ${error.message}.');
  }
}

/// What the hook of [package] reads.
Map<String, Object?> _inputFor(
  Packages packages,
  String package,
  Map<String, Object> config,
  Object? defines,
  Map<String, List<EncodedAsset>> fromDependencies,
) {
  final kept = _keptFor(packages, package);
  final shared = Directory.fromUri(kept.resolve('shared/'))
    ..createSync(recursive: true);
  final name = _digest({'': jsonEncode(config)}).substring(0, 10);
  return {
    'assets': fromDependencies,
    'config': config,
    'out_dir_shared': shared.uri.toFilePath(),
    'out_file': kept.resolve('$name/output.json').toFilePath(),
    'package_name': package,
    'package_root': packages.roots[package]!.toFilePath(),
    if (defines != null)
      'user_defines': {
        'workspace_pubspec': {
          'base_path': packages.workspace.resolve('pubspec.yaml').toFilePath(),
          'defines': defines,
        },
      },
  };
}

/// The build hooks of [_order], compiled to one program.
final class _Hooks(
  final Packages _packages,
  final List<String> _order,
  final int? _threads,
) {
  /// Another program of the workspace can reach other hooks.
  late final _kept = _packages.workspace.resolve(
    '.dart_tool/dartc/programs/${_digest({'': '$_order'})}/',
  );
  late final _executable = File.fromUri(_kept.resolve('hooks'));

  /// What each hook was compiled from.
  late final Map<String, Object?> _compiled;

  late final _record = File.fromUri(_kept.resolve('hooks.json'));

  /// The files of all hooks.
  Iterable<String> get files => _compiled.values.expand(
    (from) => ((from! as Map)['files'] as Map).keys.cast<String>(),
  );

  /// Compiles the hooks with [compile], unless the kept executable was
  /// compiled by the same compiler from files that are all the same.
  Future<_Hooks> compiled(HookCompiler compile) async {
    if (_executable.existsSync() && _record.existsSync()) {
      final kept = _record.readAsStringSync();
      final record = jsonDecode(kept) as Map<String, Object?>;
      final files = {
        for (final MapEntry(key: package, value: from) in record.entries)
          package: [...((from as Map)['files'] as Map).keys.cast<String>()],
      };
      if (jsonEncode(_compiledFrom(files)) == kept) {
        return this.._compiled = record;
      }
    }
    final staged = stagedFor(_executable.path).path;
    final source = File.fromUri(_kept.resolve('hooks.dart'))
      ..parent.createSync(recursive: true);
    replace(source, _program);
    final Map<String, List<String>> read;
    try {
      read = await compile(source.path, _packages.config.path, staged);
    } on Exception catch (error) {
      throw AssetFailure(
        'The build hooks of ${_order.join(', ')}: $error\n'
        'Pass --no-hooks and --asset to supply their assets.',
      );
    }
    publish(File(staged), _executable.path);
    _compiled = _compiledFrom({
      for (final package in _order)
        package: read[_hookOf(_packages, package).toFilePath()]!,
    });
    _record.writeAsStringSync(jsonEncode(_compiled));
    return this;
  }

  /// Runs the `main` of the hook that the first argument names with the others,
  /// if it takes any.
  String get _program => [
    for (final (index, package) in _order.indexed)
      // A URI has no quotation mark, but can have an apostrophe and a dollar.
      'import r"${_hookOf(_packages, package)}" as hook$index;',
    'void main(List<String> arguments) {',
    '  final hook = <String, Function>{',
    for (final (index, package) in _order.indexed)
      "    '$package': hook$index.main,",
    '  }[arguments.first]!;',
    '  if (hook is void Function(List<String>)) {',
    '    hook(arguments.sublist(1));',
    '  } else {',
    '    hook();',
    '  }',
    '}',
    '',
  ].join('\n');

  /// For each package, the compiler, the fingerprint of each of the [files]
  /// of its hook, and how their imports resolve. A compiler that `dart` runs is
  /// its script, and one that dartc built is the executable. As a library it is
  /// neither, and has only its version.
  Map<String, Object> _compiledFrom(Map<String, List<String>> files) {
    final compiler = [
      const String.fromEnvironment('dartc.version'),
      for (final path in [Platform.resolvedExecutable, Platform.script.path])
        '$path ${_versionOf(path)}',
    ];
    final fingerprints = <String, String>{};
    return {
      for (final MapEntry(key: package, value: files) in files.entries)
        package: {
          'compiler': compiler,
          'threads': ?_threads,
          'packages': _packages.holding(files),
          'files': {
            for (final file in files)
              file: fingerprints[file] ??= _fingerprint(Uri.file(file)),
          },
        },
    };
  }

  /// Gives the output of the hook of [package] for [input], and whether the
  /// hook ran for it.
  Future<(HookOutput, bool)> run(
    String package,
    Map<String, Object?> input,
  ) async {
    final outputFile = File(input['out_file'] as String);
    final directory = outputFile.parent..createSync(recursive: true);
    final inputFile = File('${directory.path}/input.json');
    final record = File('${directory.path}/dependencies.json');
    final environment = Map.fromEntries(
      Platform.environment.entries.where((entry) => _passes(entry.key)),
    );
    final runs = jsonEncode({
      'input': input,
      'hook': _digest({'': jsonEncode(_compiled[package])}),
      'environment': environment,
    });
    if (record.existsSync() && outputFile.existsSync()) {
      final kept =
          jsonDecode(record.readAsStringSync()) as Map<String, Object?>;
      final dependencies = (kept['dependencies'] as Map<String, Object?>)
          .cast<String, String>();
      if (kept['runs'] == runs &&
          dependencies.entries.every(
            (entry) => _fingerprint(Uri.parse(entry.key)) == entry.value,
          )) {
        return (_outputOf(package, outputFile), false);
      }
    }
    record.deleteIfExists();
    inputFile.writeAsStringSync(jsonEncode(input));
    outputFile.deleteIfExists();
    final result = await Process.run(
      _executable.path,
      [package, '--config=${inputFile.path}'],
      workingDirectory: input['package_root'] as String,
      environment: environment,
      includeParentEnvironment: false,
    );
    if (result.exitCode != 0) {
      throw AssetFailure(
        'The build hook of $package failed with exit code '
        '${result.exitCode}:\n${result.stderr}${result.stdout}',
      );
    }
    final output = _outputOf(package, outputFile);
    record.writeAsStringSync(
      jsonEncode({
        'runs': runs,
        'dependencies': {
          for (final uri in [...output.dependencies, ...output.files])
            '$uri': _fingerprint(uri),
        },
      }),
    );
    return (output, true);
  }

  HookOutput _outputOf(String package, File file) =>
      readOutput(package, jsonDecode(file.readAsStringSync()));
}

/// What tells whether the file or directory at [uri] has changed: the
/// contents of a file, the names in a directory, or nothing.
String _fingerprint(Uri uri) =>
    switch (FileSystemEntity.typeSync(uri.toFilePath())) {
      .file => hexOf(sha256(File.fromUri(uri).readAsBytesSync())),
      .directory => _digest({
        for (final entry in Directory.fromUri(uri).listSync()) entry.path: '',
      }),
      _ => '',
    };

String _versionOf(String path) {
  final FileStat(:size, :modified) = FileStat.statSync(path);
  return '$size $modified';
}

String _digest(Map<String, String> entries) => hexOf(
  sha256(
    utf8.encode(
      jsonEncode({
        for (final key in entries.keys.toList()..sort()) key: entries[key],
      }),
    ),
  ),
);

/// Whether hooks see the environment variable [name], as the official
/// runner passes it: those that locate tools, temporary directories and
/// proxies.
bool _passes(String name) =>
    _passed.contains(name) || _passedPrefixes.any(name.startsWith);

const _passed = {
  'ANDROID_HOME',
  'ANDROID_NDK',
  'ANDROID_NDK_HOME',
  'ANDROID_NDK_LATEST_HOME',
  'ANDROID_NDK_ROOT',
  'APPDATA',
  'GOPATH',
  'HOME',
  'LIBCLANG_PATH',
  'LOCALAPPDATA',
  'PATH',
  'PATHEXT',
  'PKG_CONFIG_PATH',
  'PROGRAMDATA',
  'PROCESSOR_ARCHITECTURE',
  'SYSTEMDRIVE',
  'SYSTEMROOT',
  'TEMP',
  'TMP',
  'TMPDIR',
  'USERPROFILE',
  'WINDIR',
  'http_proxy',
  'https_proxy',
  'no_proxy',
  'HTTP_PROXY',
  'HTTPS_PROXY',
  'NO_PROXY',
};

const _passedPrefixes = {
  'CARGO_',
  'CCACHE_',
  'CONAN_',
  'DOTNET_',
  'NIX_',
  'NUGET_',
  'RUSTUP_',
};

extension on File {
  void deleteIfExists() {
    if (existsSync()) deleteSync();
  }
}
