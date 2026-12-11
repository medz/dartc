import 'package:analyzer/dart/element/element.dart' show InterfaceElement;
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';
import 'package:dartc_driver/dartc_driver.dart' as ssa;

import 'builder.dart' show Unsupported;
import 'program.dart';
import 'reasons.dart';

/// Translates everything the program's `main` can reach, for [target]. It
/// checks assertions outside the SDK if [checksAssertions], and records why
/// each function is part of the program in [reasons] if it is given.
///
/// Throws [CompileFailure] at the first construct not supported yet.
HirModule translateProgram(
  SourceProgram program, {
  Target target = .macosArm64,
  bool checksAssertions = false,
  Reasons? reasons,
  Map<ssa.Declaration, String> leaves = const {},
  Map<InterfaceElement, int> classTags = const {},
}) => ProgramTranslator(
  program,
  target,
  checksAssertions: checksAssertions,
  reasons: reasons,
  leaves: leaves,
  classTags: classTags,
).translate();

/// The C interface of the resolved library, independent of code generation.
typedef LibraryInterface = ({List<CExport<SourceUnit>> entries, String header});

LibraryInterface libraryInterface(SourceProgram program, Target target) {
  final types = NativeTypes(target);
  final entries = readCExports<SourceUnit>(
    program.libraries.expand((l) => l.units),
    (u) => u.ast,
    (u, n, why) => throw u.unsupported(n, why),
    types,
  );
  if (entries.isEmpty) {
    throw CompileFailure([
      program.main.units.first.problemAt(
        0,
        'The library exports no functions.',
      ),
    ]);
  }
  return (entries: entries, header: HeaderWriter(types).write(entries));
}

HirModule translateExports(
  SourceProgram program,
  List<CExport<SourceUnit>> entries, {
  required Target target,
  required bool checksAssertions,
  Map<ssa.Declaration, String> leaves = const {},
  Map<InterfaceElement, int> classTags = const {},
}) => ProgramTranslator(
  program,
  target,
  checksAssertions: checksAssertions,
  leaves: leaves,
  classTags: classTags,
).translateExports(entries);

/// Compiles the library and writes the full C header.
({HirModule module, String header}) translateLibrary(
  SourceProgram program, {
  Target target = .macosArm64,
  bool checksAssertions = false,
}) {
  final api = libraryInterface(program, target);
  return (
    module: translateExports(
      program,
      api.entries,
      target: target,
      checksAssertions: checksAssertions,
    ),
    header: api.header,
  );
}
