/// Takes the public interface of the `dart:` libraries from their official
/// sources into `std/`, without any code that implements them.
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:dartc_sources/dartc_sources.dart';

const _usage = '''
Usage: dart run tool/std.dart <checkout> <version> <revision>

Replaces std/ by the declarations of the dart: libraries in <checkout>, one of
https://github.com/dart-lang/sdk at <revision>, which released <version>.
Each declaration stays on its line there.''';

/// What the public libraries export or name in their declarations.
const _referenced = ['_http', 'internal'];

void main(List<String> arguments) {
  if (arguments.length != 3) {
    stderr.writeln(_usage);
    exit(64);
  }
  final [checkout, version, revision] = arguments;
  final libraries = Directory('$checkout/sdk/lib');
  final std = Directory('std');
  if (std.existsSync()) std.deleteSync(recursive: true);
  // The main file of dart:_http is _http/http.dart.
  for (final name in [...StandardLibraries.public, ..._referenced]) {
    final sources = <String, String>{}, units = <String, CompilationUnit>{};
    final pending = ['$name/${name.replaceFirst(RegExp('^_'), '')}.dart'];
    while (pending.isNotEmpty) {
      final path = pending.removeLast();
      final file = File('${libraries.path}/$path');
      final source = sources[path] = file.readAsStringSync();
      final unit = units[path] = parseString(content: source).unit;
      for (final part in unit.directives.whereType<PartDirective>()) {
        pending.add('$name/${part.uri.stringValue}');
      }
    }
    final constants = _Constants();
    for (final unit in units.values) {
      unit.accept(constants);
    }
    final named = constants.namedInPublic();
    units.forEach((path, unit) {
      final interface = _Interface(sources[path]!, named);
      unit.accept(interface);
      File('${std.path}/lib/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync(interface.finish());
    });
  }
  File('${std.path}/version').writeAsStringSync('$version\n');
  File('${std.path}/revision').writeAsStringSync('$revision\n');
  File('$checkout/LICENSE').copySync('${std.path}/LICENSE');
}

/// Finds the private constants whose values are part of public ones.
final class _Constants() extends RecursiveAstVisitor<void> {
  final _private = <String, Expression>{};
  final _public = _Names();

  Set<String> namedInPublic() {
    final named = <String>{};
    for (var found = _public.names; found.isNotEmpty;) {
      named.addAll(found);
      final more = _Names();
      for (final name in found) {
        _private[name]?.accept(more);
      }
      found = more.names.difference(named);
    }
    return named;
  }

  @override
  void visitVariableDeclarationList(VariableDeclarationList node) {
    if (!node.isConst) return;
    for (final VariableDeclaration(:name, :initializer) in node.variables) {
      if (name.lexeme.startsWith('_')) {
        _private[name.lexeme] = initializer!;
      } else {
        initializer!.accept(_public);
      }
    }
  }

  @override
  void visitFormalParameterDefaultClause(FormalParameterDefaultClause node) =>
      node.accept(_public);

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    node.parameters.accept(this);
    if (node.constKeyword == null) return;
    for (final initializer in node.initializers) {
      initializer.accept(_public);
    }
  }

  // What a body holds is no part of the interface.
  @override
  void visitBlockFunctionBody(BlockFunctionBody node) {}

  @override
  void visitExpressionFunctionBody(ExpressionFunctionBody node) {}
}

/// The names in constant expressions.
final class _Names() extends RecursiveAstVisitor<void> {
  final names = <String>{};

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) => names.add(node.name);
}

/// Leaves out bodies, and what is private unless something public can depend on
/// it: types, constructors with the fields that they name, and the constants
/// [_named].
final class _Interface(final String _source, final Set<String> _named)
    extends RecursiveAstVisitor<void> {
  final _edits = <(int, int, String)>[];

  String finish() {
    _edits.sort((a, b) => a.$1.compareTo(b.$1));
    final text = StringBuffer();
    var at = 0;
    for (final (start, end, replacement) in _edits) {
      text
        ..write(_source.substring(at, start))
        ..write(replacement)
        ..write('\n' * '\n'.allMatches(_source.substring(start, end)).length);
      at = end;
    }
    text.write(_source.substring(at));
    return text.toString().replaceAll(RegExp(r'[ \t]+$', multiLine: true), '');
  }

  void _drop(AstNode node) => _edits.add((node.offset, node.end, ''));

  /// Leaves the signature of a function whose [body] follows it.
  void _declare(FunctionBody body, Token first) {
    if (body is EmptyFunctionBody || body is NativeFunctionBody) return;
    _edits
      ..add((first.offset, first.offset, 'external '))
      ..add((body.offset, body.end, ';'));
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.name.lexeme.startsWith('_')) return _drop(node);
    if (node.externalKeyword == null) {
      _declare(
        node.functionExpression.body,
        node.firstTokenAfterCommentAndMetadata,
      );
    }
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (node.name.lexeme.startsWith('_')) return _drop(node);
    if (node.externalKeyword == null) {
      _declare(node.body, node.firstTokenAfterCommentAndMetadata);
    }
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    // The constants that a constant constructor makes need its initializers.
    if (node.constKeyword == null && node.initializers.isNotEmpty) {
      _edits.add((node.separator!.offset, node.initializers.last.end, ''));
    }
    if (node.redirectedConstructor == null) {
      final body = node.body;
      if (body is! EmptyFunctionBody) {
        _edits.add((body.offset, body.end, ';'));
      }
    }
  }

  @override
  void visitFieldDeclaration(FieldDeclaration node) {
    final names = {
      for (final sibling in node.parent!.childEntities)
        if (sibling is ConstructorDeclaration)
          for (final parameter in sibling.parameters.parameters)
            if (parameter is FieldFormalParameter) parameter.name.lexeme,
    };
    _variables(node, node.fields, names.union(_named));
  }

  @override
  void visitTopLevelVariableDeclaration(TopLevelVariableDeclaration node) =>
      _variables(node, node.variables, _named);

  /// Leaves out private variables other than those with [names].
  void _variables(
    AstNode node,
    VariableDeclarationList list,
    Set<String> names,
  ) {
    if (list.variables.every(
      (v) => v.name.lexeme.startsWith('_') && !names.contains(v.name.lexeme),
    )) {
      return _drop(node);
    }
    if (list.isConst) return;
    // An initializer gives the type of a variable that states none.
    if (list.type == null) return;
    for (final variable in list.variables) {
      if (variable.initializer case final value?) {
        _edits.add((variable.equals!.offset, value.end, ''));
      }
    }
  }
}
