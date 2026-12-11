import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

/// Compiles the package's C source into the library that `lib/c_add.dart`
/// loads.
void main(List<String> arguments) => build(arguments, (input, output) async {
  await CBuilder.library(
    name: 'add',
    assetName: 'c_add.dart',
    sources: ['src/add.c'],
  ).run(input: input, output: output);
});
