import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

/// Picks the library that the package brings for the target of the program.
void main(List<String> arguments) => build(arguments, (input, output) async {
  final CodeConfig(:targetOS, :targetArchitecture) = input.config.code;
  final library = input.packageRoot.resolve(
    'native/${targetOS}_$targetArchitecture/add.bin',
  );
  output.dependencies.add(library);
  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: 'prebuilt.dart',
      linkMode: DynamicLoadingBundled(),
      file: library,
    ),
  );
});
