import 'dart:io';

import 'package:dartc/compiler.dart';

/// Run through the release API. On Linux the omitted target is only
/// inspected. Only images for hostTarget go to the execution probes.
Future<void> main(List<String> args) async {
  final root = Directory(args.single).absolute;
  const command = 'test/collection/relocated.dart';
  const library = 'test/library/steps.dart';
  final native = CompileOptions(target: hostTarget!, namesFunctions: true);
  for (final (label, target) in [
    ('omitted', const CompileOptions().target),
    ('native', native.target),
  ]) {
    final select = label == 'native';
    print('$label ${target.label}');
    final dir = Directory('${root.path}/$label')..createSync(recursive: true);
    final image = select
        ? await compileProgram(command, native)
        : await compileProgram(command);
    File('${dir.path}/app').writeAsBytesSync(image);
    for (final kind in LibraryKind.values) {
      final variant = Directory('${dir.path}/${kind.name}')..createSync();
      final suffix = switch (kind) {
        .object => 'o',
        .static => 'a',
        .shared => target == Target.macosArm64 ? 'dylib' : 'so',
      };
      final file = File('${variant.path}/steps.$suffix');
      final result = select
          ? await compileLibrary(
              library,
              kind,
              name: file.path,
              options: native,
            )
          : await compileLibrary(library, kind, name: file.path);
      file.writeAsBytesSync(result.bytes);
      File('${variant.path}/steps.h').writeAsStringSync(result.header);
      print('$label ${kind.name} ${result.bytes.length} bytes');
    }
  }
}
