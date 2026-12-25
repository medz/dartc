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
        file.failAt(node, 'A type argument is not below its bound.');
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
        read(tree.nodeAt(parts, 1));
      case final kind when kind.hasMembers:
        final own = ClassParts(parts);
        _readBounds(id, reader, tree, own.typeParameters(tree));
        read(own.superclass(tree));
        readAll(own.mixins(tree));
        readAll(own.on(tree));
        readAll(own.interfaces(tree));
      default:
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
