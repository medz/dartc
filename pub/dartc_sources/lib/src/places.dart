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
/// looks for where no real file is, named in `package:dartc_libraries`. Such a
/// path begins the text or follows a space, so the same names deeper in another
/// path stay as they are.
String shown(String text) {
  final root = '${StandardLibraries.sources}${Platform.pathSeparator}';
  final parts = text.split(root);
  var result = parts.first;
  for (final part in parts.skip(1)) {
    final end = part.indexOf('.dart');
    result += end < 0 || result.isNotEmpty && !result.endsWith(' ')
        ? '$root$part'
        : 'package:dartc_libraries/'
              '${part.substring(0, end).replaceAll(r'\', '/')}'
              '${part.substring(end)}';
  }
  return result;
}
