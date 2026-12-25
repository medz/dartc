import 'dart:io' show Platform;

import 'package:analyzer/dart/ast/ast.dart' show CompilationUnit;

import 'standard.dart';

/// Where something is, as errors name it. A file of the standard library is
/// named in `package:dartc_libraries`.
typedef Place = ({String path, int line, int column});

/// The place of [offset] in [unit].
Place placeAt(CompilationUnit unit, int offset) {
  final at = unit.lineInfo.getLocation(offset);
  return (
    path: shown(unit.declaredFragment!.source.fullName),
    line: at.lineNumber,
    column: at.columnNumber,
  );
}

/// [text] with each file of the standard library in it, which the analyzer
/// looks for where no real file is, named in `package:dartc_libraries`.
String shown(String text) {
  final parts = text.split(
    '${StandardLibraries.sources}${Platform.pathSeparator}',
  );
  for (var i = 1; i < parts.length; i++) {
    final end = parts[i].indexOf('.dart');
    parts[i] = parts[i].replaceRange(
      0,
      end,
      parts[i].substring(0, end).replaceAll(r'\', '/'),
    );
  }
  return parts.join('package:dartc_libraries/');
}
