import 'dart:convert';
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:dartc_assets/dartc_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:logging/logging.dart';
import 'package:yaml/yaml.dart';

import 'packages.dart';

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

/// The major version of `package:hooks` whose protocol this runs.
const _protocol = 2;

/// Runs the build hooks of the packages that the program at [program]
/// reaches, for programs for [target], named as `Target.label` names it.
///
/// [compile] builds one program of all the hooks, since most of each is the
/// packages that they share. The workspace's `.dart_tool/dartc/` keeps it while
/// the sources, the compiler and the [parallel] policy stay the same.
/// A hook runs again only when its input, one of these for its own sources or a
/// dependency of its last output has changed. A supply in [given] wins over a
/// hook's for the same ID, which the hook may supply in any way.
///
/// Throws [AssetFailure] if a hook cannot be compiled, fails, or supplies
/// what dartc cannot place.
Future<HookAssets> runBuildHooks(
  String program,
  String target,
  Map<String, CodeSupply> given,
  HookCompiler compile, {
  String parallel = '0',
}) async {
  final packages = packagesOf(program);
  if (packages == null) return HookAssets(given, []);
  final order = [
    for (final package in packages.reachedFrom(packages.app))
      if (File.fromUri(_hookOf(packages, package)).existsSync()) package,
  ];
  if (order.isEmpty) return HookAssets(given, []);
  final version = packages.versions['hooks']!;
  if (int.parse(version.split('.').first) != _protocol) {
    throw AssetFailure(
      '${order.first} uses hooks $version; this dartc runs hooks $_protocol.x.',
    );
  }
  final hooks = await _Hooks(packages, order, parallel).compiled(compile);
  final code = _codeFor(target)..setupLogger(Logger.detached('dartc_hooks'));
  final defines = _userDefines(packages);
  final forBuild = <String, List<EncodedAsset>>{};
  final assets = <EncodedAsset>[];
  final supplies = <String, CodeSupply>{};
  final report = <String>[];
  for (final package in order) {
    final input = _inputFor(packages, package, code, defines[package], {
      for (final dependency in packages.dependencies[package]!)
        dependency: ?forBuild[dependency],
    });
    final (output, ran) = await hooks.run(package, input, code);
    report.add(
      'build hook of $package: ${ran ? 'ran' : 'reused its last output'}',
    );
    forBuild[package] = output.assets.encodedAssetsForBuild;
    for (final asset in output.assets.encodedAssets) {
      assets.add(asset);
      final CodeAsset(:id, :linkMode, :file) = asset.asCodeAsset;
      if (given.containsKey(id)) {
        report.add('$id: --asset replaces the build hook of $package');
        continue;
      }
      supplies[id] = switch (linkMode) {
        DynamicLoadingBundled() => LibraryFile(file!.toFilePath()),
        DynamicLoadingSystem(:final uri) => SystemLibrary(uri.toFilePath()),
        LookupInProcess() => const InProcess(),
        _ => throw AssetFailure(
          '$package: Not supported yet: ${linkMode.runtimeType} for $id.',
        ),
      };
    }
  }
  final errors = await code.validateApplicationAssets(assets);
  if (errors.isNotEmpty) throw AssetFailure(errors.join('\n'));
  return HookAssets({...supplies, ...given}, report);
}

CodeAssetExtension _codeFor(String target) {
  final (os, architecture) = switch (target) {
    'macos_arm64' => (OS.macOS, Architecture.arm64),
    'macos_x64' => (OS.macOS, Architecture.x64),
    'linux_arm64' => (OS.linux, Architecture.arm64),
    'linux_x64' => (OS.linux, Architecture.x64),
    'windows_arm64' => (OS.windows, Architecture.arm64),
    'windows_x64' => (OS.windows, Architecture.x64),
    _ => throw ArgumentError.value(target, 'target'),
  };
  return CodeAssetExtension(
    targetArchitecture: architecture,
    targetOS: os,
    linkModePreference: .dynamic,
    // The oldest macOS that dartc's executables load on.
    macOS: os == .macOS
        ? MacOSCodeConfig(deploymentVersion: AppleVersion(11))
        : null,
  );
}

Uri _hookOf(Packages packages, String package) =>
    packages.roots[package]!.resolve('hook/build.dart');

/// The directory where dartc keeps what the hook of [package] makes.
Uri _keptFor(Packages packages, String package) =>
    packages.workspace.resolve('.dart_tool/dartc/hooks/$package/');

/// The `hooks: user_defines:` of the workspace's `pubspec.yaml`, by package.
Map<String, PackageUserDefines> _userDefines(Packages packages) {
  final pubspec = packages.workspace.resolve('pubspec.yaml');
  final yaml = loadYaml(File.fromUri(pubspec).readAsStringSync());
  return {
    if (yaml case {
      'hooks': {'user_defines': final Map<Object?, Object?> defines},
    })
      for (final MapEntry(:key, :value) in defines.entries)
        key as String: PackageUserDefines(
          workspacePubspec: PackageUserDefinesSource(
            defines: {
              for (final MapEntry(:key, :value)
                  in (value as Map<Object?, Object?>).entries)
                key as String: value,
            },
            basePath: pubspec,
          ),
        ),
  };
}

BuildInput _inputFor(
  Packages packages,
  String package,
  CodeAssetExtension code,
  PackageUserDefines? defines,
  Map<String, List<EncodedAsset>> fromDependencies,
) {
  final builder = BuildInputBuilder();
  code.setupBuildInput(builder);
  // Link hooks are not run, so build hooks give every asset to the program.
  builder.config.setupBuild(linkingEnabled: false);
  builder.setupBuildInput(assets: fromDependencies);
  final kept = _keptFor(packages, package);
  final shared = kept.resolve('shared/');
  Directory.fromUri(shared).createSync(recursive: true);
  builder.setupShared(
    packageRoot: packages.roots[package]!,
    packageName: package,
    outputFile: kept.resolve('${builder.computeChecksum()}/output.json'),
    outputDirectoryShared: shared,
    userDefines: defines,
  );
  return builder.build();
}

/// The build hooks of [_order], compiled to one program.
final class _Hooks(
  final Packages _packages,
  final List<String> _order,
  final String _parallel,
) {
  /// Another program of the workspace can reach other hooks.
  late final _kept = _packages.workspace.resolve(
    '.dart_tool/dartc/programs/${_digest({'': '$_order'})}/',
  );
  late final _executable = File.fromUri(_kept.resolve('hooks'));

  /// What each hook was compiled from.
  late final Map<String, Object?> _compiled;

  late final _record = File.fromUri(_kept.resolve('hooks.json'));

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
    final staged = '${_executable.path}.tmp-$pid';
    final source = File.fromUri(_kept.resolve('hooks.dart'))
      ..createSync(recursive: true)
      ..writeAsStringSync(_program);
    final Map<String, List<String>> read;
    try {
      read = await compile(source.path, _packages.config.path, staged);
    } on Exception catch (error) {
      throw AssetFailure(
        'The build hooks of ${_order.join(', ')}: $error\n'
        'Pass --no-hooks and --asset to supply their assets.',
      );
    }
    File(staged).renameSync(_executable.path);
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
  /// its script, and one that dartc built is the executable.
  Map<String, Object> _compiledFrom(Map<String, List<String>> files) {
    final compiler = [
      for (final path in [Platform.resolvedExecutable, Platform.script.path])
        '$path ${_versionOf(path)}',
    ];
    final fingerprints = <String, String>{};
    return {
      for (final MapEntry(key: package, value: files) in files.entries)
        package: {
          'compiler': compiler,
          if (_parallel != '0') 'parallel': _parallel,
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
  Future<(BuildOutput, bool)> run(
    String package,
    BuildInput input,
    CodeAssetExtension code,
  ) async {
    final directory = Directory.fromUri(input.outputFile.resolve('.'))
      ..createSync(recursive: true);
    final inputFile = File('${directory.path}/input.json');
    final outputFile = File.fromUri(input.outputFile);
    final record = File('${directory.path}/dependencies.json');
    final environment = Map.fromEntries(
      Platform.environment.entries.where((entry) => _passes(entry.key)),
    );
    final runs = jsonEncode({
      'input': input.json,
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
    inputFile.writeAsStringSync(jsonEncode(input.json));
    outputFile.deleteIfExists();
    final result = await Process.run(
      _executable.path,
      [package, '--config=${inputFile.path}'],
      workingDirectory: input.packageRoot.toFilePath(),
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
    final errors = [
      ...await ProtocolBase.validateBuildOutput(input, output),
      ...await code.validateBuildOutput(input, output),
    ];
    if (errors.isNotEmpty) {
      throw AssetFailure(
        'The build hook of $package wrote an invalid output: '
        '${errors.join('; ')}',
      );
    }
    record.writeAsStringSync(
      jsonEncode({
        'runs': runs,
        'dependencies': {
          for (final uri in [
            ...output.dependencies,
            ...code.outputFiles(output.assets.encodedAssets),
          ])
            '$uri': _fingerprint(uri),
        },
      }),
    );
    return (output, true);
  }

  BuildOutput _outputOf(String package, File file) =>
      switch (BuildOutputMaybeFailure(
        jsonDecode(file.readAsStringSync()) as Map<String, Object?>,
      )) {
        final BuildOutput output => output,
        BuildOutputFailure(:final type) => throw AssetFailure(
          'The build hook of $package failed: ${type.name}.',
        ),
      };
}

/// What tells whether the file or directory at [uri] has changed: the
/// contents of a file, the names in a directory, or nothing.
String _fingerprint(Uri uri) =>
    switch (FileSystemEntity.typeSync(uri.toFilePath())) {
      .file => sha256.convert(File.fromUri(uri).readAsBytesSync()).toString(),
      .directory => _digest({
        for (final entry in Directory.fromUri(uri).listSync()) entry.path: '',
      }),
      _ => '',
    };

String _versionOf(String path) {
  final FileStat(:size, :modified) = FileStat.statSync(path);
  return '$size $modified';
}

String _digest(Map<String, String> entries) => sha256
    .convert(
      utf8.encode(
        jsonEncode({
          for (final key in entries.keys.toList()..sort()) key: entries[key],
        }),
      ),
    )
    .toString();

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
