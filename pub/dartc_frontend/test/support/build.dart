import 'dart:io';

import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/program.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

/// What the front end builds for the program [source] on macOS, and the library
/// that the program is.
Future<({String library, ProgramFacts facts, List<MirFunction> functions})>
build(String source) async {
  final dir = Directory.systemTemp.createTempSync('dartc-frontend-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final file = File('${dir.path}/main.dart')..writeAsStringSync(source);
  final program = Program.load(
    file.path,
    StandardLibraries.read(Directory.current.uri.resolve('../../')),
  );
  final root = Model(program.tables).root;
  final mir = LibraryMir(
    machine: (isDarwin: true, isMobile: false, isWindows: false, isArm64: true),
    positionAt: program.positionAt,
    sourcesOf(root),
    entry: root.model.entryPoint!,
  );
  final built = await mir.command();
  return (
    library: '${root.uri}',
    facts: built.facts,
    functions: [for (final f in built.functions) f.code.open(built.operations)],
  );
}
