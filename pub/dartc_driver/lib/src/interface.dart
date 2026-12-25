part of '../dartc_driver.dart';

/// What C sees of a library, independent of code generation.
typedef CInterface = ({List<CExport<CompilationUnit>> entries, String header});

/// Reads the exports of the library [program], and declares them for C.
///
/// Throws [Refusal] at an export that is not supported yet.
CInterface readCInterface(Program program, Target target) {
  final types = NativeTypes(target);
  final entries = readCExports(
    program.units,
    (unit) => unit,
    (_, node, what) => throw Refusal(what, positionOf(node)),
    types,
  );
  if (entries.isEmpty) {
    throw CompileFailure([
      SourceProblem(
        program.paths.first,
        1,
        1,
        'The library exports no functions.',
      ),
    ]);
  }
  return (entries: entries, header: HeaderWriter(types).write(entries));
}
