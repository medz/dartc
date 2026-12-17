import 'dart:io';

import 'package:dartc/compiler_api.dart' show CompileFailure, SourceProblem;
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';
import 'package:analyzer/source/line_info.dart';

import 'analysis.dart';
import 'sdk.dart';

/// One resolved file.
final class SourceUnit(
  final String path,
  final CompilationUnit ast,
  final String _content,
  final LineInfo _lines,
) {
  /// The line that [offset] characters into the text that was resolved are
  /// on, from 1.
  int lineAt(int offset) => _lines.getLocation(offset).lineNumber;

  /// What traces of the stack call the file.
  late final String uri = path.startsWith('/dartc-sdk/')
      ? 'dart:${path.split('/lib/').last.split('/native/').last}'
      : Uri.file(path).toString();

  /// The text of [node] in the file.
  String textOf(AstNode node) => _content.substring(node.offset, node.end);

  /// A problem at [offset] characters into the text that was resolved.
  SourceProblem problemAt(int offset, String message) {
    final at = _lines.getLocation(offset);
    return SourceProblem(path, at.lineNumber, at.columnNumber, message);
  }

  /// A problem at the start of [node].
  SourceProblem problem(AstNode node, String message) =>
      problemAt(node.offset, message);
}

/// One resolved library.
final class SourceLibrary(
  final LibraryElement element,
  Iterable<SourceUnit> units,
) {
  final List<SourceUnit> units = .unmodifiable(units);
}

/// Translation may never need declarations from an imported SDK library.
final class _SdkLibrary(
  @override final LibraryElement element,
  final List<SourceUnit> Function() _read,
) implements SourceLibrary {
  @override
  late final List<SourceUnit> units = _read();
}

/// A program free of static errors.
///
/// [libraries] starts with the one holding `main` and includes every library
/// reached outside the SDK. Of the SDK, [sdk] has those that can be compiled
/// and are reached, and the runtime.
final class SourceProgram._(
  final List<SourceLibrary> libraries, [
  final List<SourceLibrary> sdk = const [],
]) {
  SourceLibrary get main => libraries.first;
}

/// Resolves the program at [path] against the libraries of [sdk], and its
/// packages with the package configuration file [packages], if given.
///
/// [needsRuntime] inspects the checked source before any runtime libraries
/// are prepared. The same analysis supplies them if requested.
/// Throws [CompileFailure] if it, or any library it reaches outside the SDK,
/// has a static error.
Future<SourceProgram> loadProgram(
  String path, {
  required SdkSources sdk,
  String? packages,
  Future<bool> Function(SourceProgram)? needsRuntime,
}) async {
  final file = File(path);
  if (!file.existsSync()) {
    throw CompileFailure([SourceProblem(path, 1, 1, 'File not found.')]);
  }
  final resolved = file.resolveSymbolicLinksSync();
  final analysis = Analysis(resolved, sdk, packages);
  try {
    return await _read(analysis, resolved, needsRuntime: needsRuntime);
  } finally {
    await analysis.close();
  }
}

/// Entries from a single immutable checkout with one SDK and package map.
final class SourceSnapshot(String root, SdkSources sdk, String packages) {
  final _analysis = Analysis(root, sdk, packages);

  Future<SourceProgram> load(String path) =>
      _read(_analysis, path, fixed: true);

  Future<void> close() => _analysis.close();
}

/// Check every reachable source unit before asking which bodies to build.
Future<SourceProgram> _read(
  Analysis analysis,
  String path, {
  bool fixed = false,
  Future<bool> Function(SourceProgram)? needsRuntime,
}) async {
  final libraries = await analysis.resolve(path, fixed: fixed);
  SourceUnit unitOf(ResolvedUnitResult result) =>
      SourceUnit(result.path, result.unit, result.content, result.lineInfo);
  final problems = [
    for (final library in libraries)
      for (final unit in library.units)
        for (final diagnostic in unit.diagnostics)
          if (diagnostic.severity == Severity.error)
            unitOf(unit).problemAt(diagnostic.offset, diagnostic.message),
  ];
  if (problems.isNotEmpty) throw CompileFailure(problems);
  SourceLibrary library(ResolvedLibraryResult result) =>
      SourceLibrary(result.element, result.units.map(unitOf));
  final own = List<SourceLibrary>.unmodifiable(libraries.map(library));
  if (needsRuntime != null) {
    final source = SourceProgram._(own);
    if (!await needsRuntime(source)) return source;
  }
  return SourceProgram._(
    own,
    List.unmodifiable([
      for (final sdk in await analysis.runtime(libraries))
        _SdkLibrary(
          sdk.element,
          () => List.unmodifiable(sdk.read().map(unitOf)),
        ),
    ]),
  );
}
