import 'dart:io' show Platform;

// The analyzer has no public way to give a cached library its offsets.
// ignore_for_file: implementation_imports
import 'package:analyzer/dart/analysis/utilities.dart' show parseString;
import 'package:analyzer/dart/ast/ast.dart' show CompilationUnit;
import 'package:analyzer/dart/element/element.dart' show ExecutableElement;
import 'package:analyzer/src/dart/element/element.dart'
    show LibraryFragmentImpl;
import 'package:analyzer/src/summary2/informative_data.dart'
    show InformativeDataApplier;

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

/// Where the name of [element] is.
Place placeOf(ExecutableElement element) {
  final fragment = element.firstFragment;
  final unit = fragment.libraryFragment as LibraryFragmentImpl;
  final path = unit.source.fullName;
  // One from the cache has no offsets until somebody asks.
  if (unit.codeOffset == null) {
    InformativeDataApplier().applyFromUnit(
      unit,
      parseString(content: unit.source.contents.data).unit,
    );
  }
  final at = unit.lineInfo.getLocation(fragment.nameOffset ?? fragment.offset);
  return (path: shown(path), line: at.lineNumber, column: at.columnNumber);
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
