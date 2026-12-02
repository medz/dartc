import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

import 'src/prelink.dart';
import 'src/recipes.dart';
import 'src/unpack.dart';

Future<void> main(List<String> arguments) => build(arguments, (
  input,
  output,
) async {
  if (!input.config.buildCodeAssets) return;
  final config = input.config.code;
  final os = config.targetOS, arch = config.targetArchitecture;
  final name = switch ((os, arch)) {
    (OS.macOS, Architecture.arm64) => 'libdartc.dylib',
    (OS.linux, Architecture.arm64 || Architecture.x64) => 'libdartc.so',
    _ => null,
  };
  if (name == null) return;
  final base = input.packageRoot.resolve('native/');
  final target = base.resolve('${os}_$arch/');
  final core = File.fromUri(target.resolve(name));
  final resource = File.fromUri(base.resolve('dartc.resource'));
  output.dependencies.add(core.uri);
  final checkout = File.fromUri(input.packageRoot.resolve('src/pubspec.yaml'));
  var library = core;
  if (checkout.existsSync() && !core.existsSync()) return;
  if (resource.existsSync() || !checkout.existsSync()) {
    final recipe = File.fromUri(base.resolve('dartc.install'));
    output.dependencies.addAll([resource.uri, recipe.uri]);
    library = File.fromUri(input.outputDirectory.resolve(name));
    final files = await Future.wait([
      core.readAsBytes(),
      resource.readAsBytes(),
      recipe.readAsBytes(),
    ]);
    final image = withResource(files[2], (plans) {
      final plan = targetRecipe(plans, '${os}_$arch');
      return withResource(files[1], (pool) => prelink(files[0], pool, plan));
    });
    final work = await library.parent.createTemp('dartc-image-');
    try {
      final temp = File.fromUri(work.uri.resolve(name));
      await temp.writeAsBytes(image);
      await temp.rename(library.path);
    } finally {
      await work.delete(recursive: true);
    }
  }
  if (checkout.existsSync() && !resource.existsSync()) {
    output.dependencies.add(base);
  }
  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: 'compiler.dart',
      linkMode: DynamicLoadingBundled(),
      file: library.uri,
    ),
  );
});
