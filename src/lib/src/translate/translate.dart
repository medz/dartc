import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';
import 'package:dartc_driver/dartc_driver.dart' as ssa;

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
}) => ProgramTranslator(
  program,
  target,
  checksAssertions: checksAssertions,
  reasons: reasons,
  leaves: leaves,
).translate();

/// Translates everything that the functions which the program exports can
/// reach, and writes a header of C for those. Calls of the functions in
/// [leaves] go to their symbols, and C calls those in [leafExports] directly.
/// There is no module where every export is one of those.
({HirModule? module, String header}) translateLibrary(
  SourceProgram program, {
  Target target = .macosArm64,
  bool checksAssertions = false,
  Map<ssa.Declaration, String> leaves = const {},
  Set<ssa.Declaration> leafExports = const {},
}) => ProgramTranslator(
  program,
  target,
  checksAssertions: checksAssertions,
  leaves: leaves,
  leafExports: leafExports,
).translateLibrary();
