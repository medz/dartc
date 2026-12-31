part of '../dartc_driver.dart';

/// Reads the exports of the library [program], and declares them for C.
({List<CExport> entries, String header}) _readCInterface(
  Program program,
  Model model,
  Target target, {
  required bool isolatePerThread,
}) {
  final types = NativeTypes(target);
  final entries = readCExports(
    program.libraries.map(model.library),
    (element, what) => throw Refusal(what, _placeOf(program, element)),
    types,
  );
  if (entries.isEmpty) {
    throw CompileFailure([
      SourceProblem(
        program.paths.first,
        1,
        1,
        'library exports no functions: mark one with @Export of '
        'package:dartc/ffi.dart',
      ),
    ]);
  }
  final header = HeaderWriter(types)
      .write(entries, isolatePerThread: isolatePerThread);
  return (entries: entries, header: header);
}

/// Where [element] is declared.
Position _placeOf(Program program, Element element) {
  final (file, offset) = element.model.placeOf(element);
  return program.positionAt(file, offset);
}
