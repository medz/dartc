import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

/// Where the compiler puts records of numbers with field names in a collection.
///
/// A type argument that is a record of numbers has code of its own, so that a
/// program does not allocate for it. Each kind of record adds about 100 KB to
/// the compiler, for as many lists, maps and iterables as it goes through. An
/// object of a class shares the code of all other references, and a record
/// without names that of all records with the same numbers.
List<String> collectedNumberRecords(Iterable<String> paths) {
  final types = _Types();
  final units = {
    for (final path in paths)
      path: parseString(content: File(path).readAsStringSync()).unit,
  };
  units.forEach(types.declare);
  final found = <String>[];
  units.forEach((path, unit) => unit.accept(_Arguments(types, path, found)));
  return found;
}

/// The types of the compiler by name. A private one belongs to its package.
final class _Types() {
  final _named = <String, TypeAnnotation>{};

  static const _numbers = {'int', 'double', 'num', 'bool'};

  String _key(String path, String name) =>
      name.startsWith('_') ? '${path.split('/')[1]} $name' : name;

  void declare(String path, CompilationUnit unit) {
    for (final declaration in unit.declarations) {
      final (name, type) = switch (declaration) {
        GenericTypeAlias(:final name, :final type) => (name, type),
        ExtensionTypeDeclaration(
          :final PrimaryConstructorDeclaration namePart,
        ) =>
          (namePart.typeName, namePart.formalParameters.parameters.single.type),
        _ => (null, null),
      };
      if (name != null && type != null) {
        _named[_key(path, name.lexeme)] = type;
      }
    }
  }

  /// Whether [type] is a number or a record of numbers.
  bool isExact(String path, TypeAnnotation type) =>
      switch (_resolved(path, type)) {
        NamedType(:final name) => _numbers.contains(name.lexeme),
        final RecordTypeAnnotation type => _fields(
          type,
        ).every((field) => isExact(path, field)),
        _ => false,
      };

  /// Whether [type] is a record with a field name or has one that is.
  bool hasNames(String path, TypeAnnotation type) =>
      switch (_resolved(path, type)) {
        final RecordTypeAnnotation type =>
          type.namedFields != null ||
              _fields(type).any((field) => hasNames(path, field)),
        _ => false,
      };

  TypeAnnotation _resolved(String path, TypeAnnotation type) {
    var at = type;
    while (at is NamedType) {
      final next = _named[_key(path, at.name.lexeme)];
      if (next == null) break;
      at = next;
    }
    return at;
  }

  Iterable<TypeAnnotation> _fields(RecordTypeAnnotation type) => [
    for (final field in type.positionalFields) field.type,
    if (type.namedFields case final named?)
      for (final field in named.fields) field.type,
  ];
}

final class _Arguments(
  final _Types _types,
  final String _path,
  final List<String> _found,
) extends RecursiveAstVisitor<void> {
  @override
  void visitTypeArgumentList(TypeArgumentList node) {
    for (final type in node.arguments) {
      if (_types.isExact(_path, type) && _types.hasNames(_path, type)) {
        _found.add('$_path $type');
      }
    }
    super.visitTypeArgumentList(node);
  }
}
