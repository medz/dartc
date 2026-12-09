import 'dart:io';

import 'package:dartc/compiler.dart';

Future<void> main() async {
  final options = CompileOptions(
    target: hostTarget!,
    environment: const {'BUILDER': 'api'},
  );
  writeProgram(await compileProgram('program.dart', options), 'from_api');
  final object = await compileLibrary(
    'program.dart',
    .object,
    name: 'add.o',
    options: options,
  );
  File('add.o').writeAsBytesSync(object.bytes);
  File('add.h').writeAsStringSync(object.header);
}
