import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

Future<void> main(List<String> arguments) =>
    build(arguments, (input, output) async {
      if (!input.config.buildCodeAssets) return;
      final config = input.config.code;
      final os = config.targetOS, arch = config.targetArchitecture;
      final name = switch ((os, arch)) {
        (OS.macOS, Architecture.arm64) => 'libdartc.dylib',
        (OS.linux, Architecture.arm64 || Architecture.x64) => 'libdartc.so',
        _ => null,
      };
      if (name == null) return;
      final library = input.packageRoot.resolve('native/${os}_$arch/$name');
      output.dependencies.add(library);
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
