import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

/// The names in [compiler] that say something else in another one of
/// [libraries], which are the sources of the libraries that dartc brings.
///
/// The front end asks for functions and classes of the libraries by name, also
/// for private ones, and has to find the same one whatever a program imports.
List<String> ambiguousNames(
  Iterable<String> libraries,
  Iterable<String> compiler,
) {
  final owners = <String, Set<String>>{};
  for (final path in libraries) {
    final unit = _parsed(path);
    final part = unit.directives.whereType<PartOfDirective>().firstOrNull;
    final library = part == null
        ? path
        : Uri.file(path).resolve(part.uri!.stringValue!).toFilePath();
    for (final declaration in unit.declarations) {
      final name = switch (declaration) {
        FunctionDeclaration(:final name) => name,
        ClassDeclaration(:final namePart) => namePart.typeName,
        _ => null,
      };
      if (name != null) (owners[name.lexeme] ??= {}).add(library);
    }
  }
  final found = <String>[];
  for (final path in compiler) {
    _parsed(path).accept(
      _Texts((text) {
        final all = owners[text] ?? const {};
        if (all.length > 1) found.add('$path: $text of ${all.join(', ')}');
      }),
    );
  }
  return found;
}

/// The strings in [compiler] that name a package of a program.
///
/// dartc compiles all packages alike. What makes one of them fast has to be
/// something that the optimizer sees in the code of any. The packages that dartc
/// itself is made of declare what the compiler implements.
List<String> namedPackages(Iterable<String> compiler) {
  final found = <String>[];
  final name = RegExp(r'^package:(?!dartc(_libraries)?/)\w+');
  for (final path in compiler) {
    for (final part in _parsed(path).childEntities) {
      if (part is! CompilationUnitMember) continue;
      part.accept(
        _Texts((text) {
          if (name.hasMatch(text)) found.add('$path: $text');
        }),
      );
    }
  }
  return found;
}

CompilationUnit _parsed(String path) => parseString(
  content: File(path).readAsStringSync(),
  path: path,
  throwIfDiagnostics: false,
).unit;

/// Calls [_found] with the value of each string without interpolation.
final class _Texts(final void Function(String text) _found)
    extends RecursiveAstVisitor<void> {
  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) => _found(node.value);
}
