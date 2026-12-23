import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

void main(List<String> arguments) => build(arguments, (input, output) async {
  await CBuilder.library(
    name: 'add',
    assetName: 'c_add.dart',
    sources: ['src/add.c'],
  ).run(input: input, output: output);
});
