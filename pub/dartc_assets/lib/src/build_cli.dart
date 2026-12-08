import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:file/local.dart';
import 'package:hooks_runner/hooks_runner.dart';
import 'package:logging/logging.dart';
import 'package:package_config/package_config.dart';

import 'build_options.dart';
import 'macos_names.dart';

/// Builds the program that [arguments] tell, with the code assets that the
/// build hooks of its packages make, as `dart build cli` does. [compile] runs
/// the compiler's command with its arguments. [targets] are what the compiler
/// builds for, such as `linux_x64`, and [host] is the one this machine is, if
/// any. Gives the exit code.
Future<int> buildCli(
  List<String> arguments, {
  required StringSink output,
  required StringSink errors,
  required List<String> targets,
  required String? host,
  required Future<int> Function(List<String> arguments) compile,
}) async {
  if (arguments.contains('-h') || arguments.contains('--help')) {
    output.writeln(buildUsage);
    return 0;
  }
  try {
    final options = BuildOptions(arguments, targets, host);
    return await _Build(options, output, errors, compile).run();
  } on BuildRefusal catch (refusal) {
    errors.writeln(refusal.message);
    return refusal.code;
  }
}

final class _Build(
  final BuildOptions _options,
  final StringSink _output,
  final StringSink _errors,
  final Future<int> Function(List<String>) _compile,
) {
  static const _files = LocalFileSystem();

  late final _entry = File(_options.entry).absolute.uri.normalizePath();
  late final _bundle = Directory(_options.output).absolute.uri
      .normalizePath()
      .resolve('bundle/');
  late final _bin = _bundle.resolve('bin/'), _lib = _bundle.resolve('lib/');

  Future<int> run() async {
    if (!File.fromUri(_entry).existsSync()) {
      throw BuildRefusal('Error: ${_entry.toFilePath()}: file not found.');
    }
    final out = _bundle.resolve('..');
    if (File.fromUri(out.resolve('pubspec.yaml')).existsSync()) {
      throw BuildRefusal(
        "'dartc build' refuses to delete your project.\n"
        'Requested output directory: ${out.toFilePath()}',
        128,
      );
    }
    final runner = await _runner();
    final assets = await _assets(runner);
    final staticAssets = [
      for (final asset in assets)
        if (asset.linkMode == StaticLinking()) asset,
    ];
    if (staticAssets.isNotEmpty) {
      throw BuildRefusal(
        "'dartc build' does not yet support CodeAssets with static linking.\n"
        'Use linkMode as dynamic library instead.',
      );
    }
    final outDirectory = Directory.fromUri(out);
    if (outDirectory.existsSync()) outDirectory.deleteSync(recursive: true);
    Directory.fromUri(_bin).createSync(recursive: true);
    Directory.fromUri(_lib).createSync(recursive: true);
    final temporary = Directory.systemTemp.createTempSync('dartc-build-');
    try {
      final mapping = File('${temporary.path}/native_assets.yaml')
        ..writeAsStringSync(await _bundleAssets(assets));
      final name = _entry.pathSegments.last.replaceFirst(
        RegExp(r'\.dart$'),
        '',
      );
      final program = _bin.resolveUri(Uri.file(name)).toFilePath();
      final code = await _compile([
        _entry.toFilePath(),
        '-o',
        program,
        '--target',
        _options.target.replaceAll('_', '-'),
        '--native-assets',
        mapping.path,
        if (_options.checksAssertions) '--enable-asserts',
      ]);
      if (code == 0) _output.writeln('Generated: $program');
      return code;
    } finally {
      temporary.deleteSync(recursive: true);
    }
  }

  /// What runs the hooks of the packages the entry point depends on.
  Future<NativeAssetsBuildRunner> _runner() async {
    // As `dart build` does, a package config counts with its package graph.
    final configUri =
        _findUp(
          _entry,
          '.dart_tool/package_graph.json',
        )?.resolve('package_config.json') ??
        (throw BuildRefusal(
          'Error: Could not find a package config mapping. Run `dart pub get`.',
        ));
    final config = await loadPackageConfigUri(configUri);
    final rootName =
        _options.rootPackage ??
        config.packageOf(_entry)?.name ??
        (throw BuildRefusal(
          "Error: The entrypoint '${_entry.toFilePath()}' does not reside in "
          'any package defined in the package config at '
          "'${configUri.toFilePath()}'.",
        ));
    final workspace = configUri.resolve('../pubspec.yaml');
    final pubspec = File.fromUri(workspace).existsSync()
        ? workspace
        : _findUp(_entry, 'pubspec.yaml');
    return NativeAssetsBuildRunner(
      logger: _logger,
      dartExecutable: Uri.file(_dart ?? Platform.resolvedExecutable),
      fileSystem: _files,
      packageLayout: PackageLayout.fromPackageConfig(
        _files,
        config,
        configUri,
        rootName,
        includeDevDependencies: _hasDevEntry(config[rootName]),
      ),
      userDefines: UserDefines(workspacePubspec: pubspec),
    );
  }

  /// Whether the entry point is outside the package's `bin/` and `lib/`, so
  /// the package's development dependencies count.
  bool _hasDevEntry(Package? package) {
    if (package == null) return true;
    final entry = _entry.toString();
    return !entry.startsWith(package.root.resolve('bin/').toString()) &&
        !entry.startsWith(package.root.resolve('lib/').toString());
  }

  /// The code assets that build and link hooks give.
  Future<List<CodeAsset>> _assets(NativeAssetsBuildRunner runner) async {
    final hooks = await runner.packagesWithBuildHooks();
    if (hooks.isEmpty) return const [];
    if (_dart == null) {
      throw BuildRefusal(
        'The build hooks of $hooks need the Dart SDK: dart is not on PATH.',
      );
    }
    final os = OS.fromString(_options.os);
    final extensions = [
      CodeAssetExtension(
        targetOS: os,
        targetArchitecture: Architecture.fromString(_options.architecture),
        linkModePreference: .dynamic,
        macOS: os == OS.macOS
            ? MacOSCodeConfig(deploymentVersion: AppleVersion(_minimumMacOS))
            : null,
      ),
    ];
    final built = await runner.build(
      extensions: extensions,
      linkingEnabled: true,
    );
    if (built.isFailure) throw BuildRefusal('Running build hooks failed.');
    final linked = await runner.link(
      extensions: extensions,
      buildResult: built.success,
    );
    if (linked.isFailure) throw BuildRefusal('Running link hooks failed.');
    return [
      for (final asset in [
        ...built.success.encodedAssets,
        ...linked.success.encodedAssets,
      ])
        if (asset.isCodeAsset) CodeAsset.fromEncoded(asset),
    ];
  }

  /// Copies the libraries of [assets] into the bundle and gives the
  /// `native_assets.yaml` that tells the program where they are.
  Future<String> _bundleAssets(List<CodeAsset> assets) async {
    final target = Target.fromString(_options.target);
    final mapped = <KernelAsset>[];
    final copied = <File>[];
    for (final asset in assets) {
      final path = switch (asset.linkMode) {
        DynamicLoadingSystem(:final uri) => KernelAssetSystemPath(uri),
        LookupInExecutable() => KernelAssetInExecutable(),
        LookupInProcess() => KernelAssetInProcess(),
        DynamicLoadingBundled() => _copy(asset.file!, copied),
        final mode => throw BuildRefusal(
          'Unsupported NativeCodeAsset linkMode ${mode.runtimeType} in '
          'asset ${asset.id}',
        ),
      };
      mapped.add(KernelAsset(id: asset.id, target: target, path: path));
    }
    if (target.os == OS.macOS && copied.isNotEmpty) await relinkDylibs(copied);
    return KernelAssets(mapped).toNativeAssetsFile();
  }

  KernelAssetPath _copy(Uri file, List<File> copied) {
    final name = file.pathSegments.last;
    copied.add(
      File.fromUri(file).copySync(_lib.resolveUri(Uri.file(name)).toFilePath()),
    );
    return KernelAssetRelativePath(Uri.file('../lib/$name'));
  }

  late final _logger = Logger.detached('dartc build')
    ..onRecord.listen((record) {
      if (record.level >= Level.SEVERE) {
        _errors.writeln(record.message);
      } else if (record.level >= Level.WARNING) {
        _output.writeln(record.message);
      }
    });
}

/// The oldest macOS that programs run on, as the Dart SDK builds for.
const _minimumMacOS = 12;

/// The Dart SDK's `dart`, which runs build hooks.
final String? _dart = () {
  final self = Platform.resolvedExecutable;
  if (self.endsWith('/dart')) return self;
  for (final folder in (Platform.environment['PATH'] ?? '').split(':')) {
    final dart = File('$folder/dart');
    if (folder.isNotEmpty && dart.existsSync()) {
      return dart.resolveSymbolicLinksSync();
    }
  }
  return null;
}();

/// Where [name] is in the folder of [from] or in one above it.
Uri? _findUp(Uri from, String name) {
  for (var folder = from.resolve('.'); ; folder = folder.resolve('..')) {
    final found = folder.resolve(name);
    if (File.fromUri(found).existsSync()) return found;
    if (folder.path == '/') return null;
  }
}
