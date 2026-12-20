import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../test/support/compile.dart';

Future<void> main() async {
  await omittedTarget();
  await requiredBodies();
}

Future<void> omittedTarget() async {
  const options = CompileOptions();
  final api = File('build/results/default-target.o').absolute;
  final one = File('build/control/direct.dart').absolute;
  final defaultBuild = await buildLibrary(
    one.path,
    LibraryKind.object,
    await packagedSdk(options.target),
    options: options,
    name: api.path,
    ssaContract: SsaObjectContract(
      allowsLegacy: false,
      requiredBodies: {(library: one.uri.toString(), name: 'combine')},
    ),
  );
  api.writeAsBytesSync(defaultBuild.bytes);
  print('Omitted target ${options.target.label} ${defaultBuild.backend}');
}

Future<void> requiredBodies() async {
  final sdk = await packagedSdk(target);
  final matrix = Directory('build/results/matrix').absolute;
  for (final simplify in [true, false]) {
    final mode = simplify ? 'mir' : 'plain';
    final config = CompileOptions(
      target: target,
      optimizations: {
        for (final o in Optimization.values)
          if (simplify || o != Optimization.simplifyMir) o,
      },
    );
    for (final entry in ['steps', 'direct', 'record', 'select', 'features']) {
      final mixed = entry == 'features';
      final leaf = !mixed && entry != 'steps';
      final source = File(
        '${leaf ? "build/control" : "test/library"}/$entry.dart',
      ).absolute;
      final names = leaf
          ? ['combine']
          : mixed
          ? ['step']
          : [
              'step',
              'callStep',
              'directSum',
              'recordSum',
              'narrowStep',
              'listSum',
              'listSums',
            ];
      for (final kind in LibraryKind.values) {
        if (mixed && kind == LibraryKind.object) continue;
        final suffix = switch (kind) {
          .object => 'o',
          .static => 'a',
          .shared => Platform.isMacOS ? 'dylib' : 'so',
        };
        final stem = leaf ? 'leaf' : entry;
        for (final selection in ['default', if (!mixed) 'strict']) {
          final id = '$mode-$selection/$entry/${kind.name}';
          final base = '${matrix.path}/$id/$stem';
          final output = File('$base.$suffix');
          final built = await buildLibrary(
            source.path,
            kind,
            sdk,
            name: output.path,
            options: config,
            ssaContract: SsaObjectContract(
              allowsLegacy: mixed,
              requiredBodies: {
                for (final name in names)
                  (library: source.uri.toString(), name: name),
              },
            ),
          );
          final command = sha256.convert(output.readAsBytesSync());
          final api = sha256.convert(built.bytes);
          print(
            '$id ${target.label} ${built.backend} $names CLI=$command API=$api',
          );
          if (api != command ||
              built.header != File('$base.h').readAsStringSync()) {
            throw StateError('CLI and checked API differ for $id');
          }
        }
      }
    }
  }
}
