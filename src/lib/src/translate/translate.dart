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
  void Function(ssa.Declaration)? checkBinding,
}) => ProgramTranslator(
  program,
  target,
  checksAssertions: checksAssertions,
  reasons: reasons,
  leaves: leaves,
  checkBinding: checkBinding,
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
  void Function(ssa.Declaration)? checkBinding,
}) => ProgramTranslator(
  program,
  target,
  checksAssertions: checksAssertions,
  leaves: leaves,
  checkBinding: checkBinding,
).translateExports(entries);

/// Translates the exports outside [leafExports] and preserves the full C header.
({HirModule? module, String header}) translateLibrary(
  SourceProgram program, {
  Target target = .macosArm64,
  bool checksAssertions = false,
  Map<ssa.Declaration, String> leaves = const {},
  Set<ssa.Declaration> leafExports = const {},
}) {
  final api = libraryInterface(program, target);
  final entries = api.entries
      .where((e) => !leafExports.contains(ssa.declarationOf(e.element)))
      .toList();
  return (
    module: entries.isEmpty
        ? null
        : translateExports(
            program,
            entries,
            target: target,
            checksAssertions: checksAssertions,
            leaves: leaves,
          ),
    header: api.header,
  );
}
