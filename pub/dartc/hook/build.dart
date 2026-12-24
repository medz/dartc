import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

Future<void> main(List<String> arguments) =>
    build(arguments, (input, output) async {
      if (!input.config.buildCodeAssets) return;
      final config = input.config.code;
      final os = config.targetOS, arch = config.targetArchitecture;
      final name = switch ((os, arch)) {
        (OS.macOS, Architecture.arm64 || Architecture.x64) => 'libdartc.dylib',
        (OS.linux, Architecture.arm64 || Architecture.x64) => 'libdartc.so',
        (OS.windows, Architecture.arm64 || Architecture.x64) => 'dartc.dll',
        _ => null,
      };
      if (name == null) return;
      output.assets.code.add(
        CodeAsset(
          package: input.packageName,
          name: 'memory.dart',
          linkMode: os == OS.windows
              ? DynamicLoadingSystem(Uri.file('ucrtbase.dll'))
              : LookupInProcess(),
        ),
      );
      final library = input.packageRoot.resolve('native/${os}_$arch/$name');
      output.dependencies.add(_dependencyOn(library));
      // Pub omits .pubignore from the archive. Only the checkout can
      // bootstrap the compiler before its native library has been built.
      if (!File.fromUri(library).existsSync() &&
          File.fromUri(input.packageRoot.resolve('.pubignore')).existsSync()) {
        return;
      }
      output.assets.code.add(
        CodeAsset(
          package: input.packageName,
          name: 'compiler.dart',
          linkMode: DynamicLoadingBundled(),
          file: library,
        ),
      );
    });

/// [library], or while it is missing the nearest directory that will hold it.
/// The runner takes a missing file as just modified, and the directory's
/// listing changes when the library appears.
Uri _dependencyOn(Uri library) {
  var at = library;
  while (FileSystemEntity.typeSync(at.toFilePath()) == .notFound) {
    at = at.resolve(at.path.endsWith('/') ? '..' : '.');
  }
  return at;
}
