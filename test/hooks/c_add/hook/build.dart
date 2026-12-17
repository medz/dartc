import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

void main(List<String> arguments) => build(arguments, (input, output) async {
  final source = input.packageRoot.resolve('src/add.c');
  final library = input.outputDirectory.resolve(
    Platform.isMacOS ? 'libadd.dylib' : 'libadd.so',
  );
  final result = await Process.run('cc', [
    if (Platform.isMacOS) '-dynamiclib' else ...['-shared', '-fPIC'],
    source.toFilePath(),
    '-o',
    library.toFilePath(),
  ]);
  if (result.exitCode != 0) throw StateError('${result.stderr}');
  output.dependencies.add(source);
  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: 'c_add.dart',
      linkMode: DynamicLoadingBundled(),
      file: library,
    ),
  );
});
