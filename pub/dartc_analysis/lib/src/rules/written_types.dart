import 'package:dartc_syntax/dartc_syntax.dart';

import '../declarations.dart';
import '../headers.dart';
import '../ids.dart';
import '../program.dart';
import '../type_reader.dart';

/// Checks the types that are written in declarations, but not in bodies.
final class WrittenTypes(final Program _program) {
  Declarations get _declarations => _program.declarations;

  void check(DeclarationId id) {
    final file = _declarations.fileOf(id), tree = file.tree;
    final parts = tree.rightPlace(_declarations.nodeOf(id));
    final reader = _program.headers.readerOf(
      id,
      see: (node, id, arguments) {
        if (_program.bounds.isWell(id, arguments)) return;
        file.failAt(node, 'type argument does not match its bound');
      },
    );
    void read(Node node) {
      if (!node.isNone) reader.read(node);
    }

    void readAll(Place list) {
      for (var i = 0; i < tree.count(list); i++) {
        read(tree.itemNode(list, i));
      }
    }

    switch (_declarations.kind(id)) {
      case .function:
        final function = FunctionParts(parts);
        _readBounds(id, reader, tree, function.typeParameters(tree));
        read(function.result(tree));
        reader.readParameters(function.parameters(tree));
      case .constructor:
        reader.readParameters(ConstructorParts(parts).parameters(tree));
      case .variable:
        read(_declarations.typeOf(id));
      case .alias:
        _readBounds(id, reader, tree, tree.placeAt(parts, 0));
        _checkAliased(id, tree.nodeAt(parts, 1), reader);
      case final kind when kind.hasMembers:
        final own = ClassParts(parts);
        _readBounds(id, reader, tree, own.typeParameters(tree));
        if (kind == .enumeration) _checkValues(id);
        read(own.superclass(tree));
        readAll(own.mixins(tree));
        readAll(own.on(tree));
        readAll(own.interfaces(tree));
      default:
    }
  }

  /// Checks that what an alias stands for keeps to the bounds itself.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L21464-L21468)
  void _checkAliased(DeclarationId id, Node node, TypeReader reader) {
    final type = reader.read(node), types = _program.types;
    if (types.kind(type) == .interface &&
        !_program.bounds.isRegular(
          types.classOf(type),
          types.arguments(type),
        )) {
      reader.failAt(node, 'type argument does not match its bound');
    }
  }

  /// Checks that the enum [id] can be named without type arguments, as the list
  /// of its values does.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.17/enhanced-enums/feature-specification.md#L150)
  void _checkValues(DeclarationId id) {
    if (!_program.bounds.isWell(id, _program.headers.writtenDefaultsOf(id))) {
      _declarations.fail(
        id,
        "type argument of 'values' does not match its bound",
      );
    }
  }

  void _readBounds(
    DeclarationId id,
    TypeReader reader,
    Tree tree,
    Place typeParameters,
  ) {
    for (var i = 0; i < tree.count(typeParameters); i++) {
      final bound = tree.rightNode(tree.itemNode(typeParameters, i));
      if (!bound.isNone) reader.read(bound);
    }
    final (first, count) = _program.headers.variablesOf(id);
    for (var i = 0; i < count; i++) {
      final variable = VariableId(first.index + i);
      if (_program.headers.isBelowItself(variable, _program.members.erased)) {
        reader.failAt(tree.itemNode(typeParameters, i), Headers.belowItself);
      }
    }
  }
}
