import 'package:dartc_syntax/dartc_syntax.dart';

import '../constants/constant_expressions.dart';
import '../declarations.dart';
import '../ids.dart';
import '../inference.dart';
import '../libraries.dart';
import '../program.dart';

/// Finds annotations of declarations that are not constant. Those of variables
/// inside of a function are looked at with it.
final class AnnotationRules(final Program _program) {
  Declarations get _declarations => _program.declarations;

  void checkLibrary(Library library) {
    for (final file in library.files) {
      final tree = file.tree, unit = file.unit;
      _check(library.id, file, [
        ..._nodes(tree, tree.leftPlace(unit)),
        ..._nodes(tree, tree.rightPlace(unit)),
      ]);
    }
  }

  /// Checks what is directly in the class or extension [id].
  void checkMembers(DeclarationId id) {
    final file = _declarations.fileOf(id), tree = file.tree;
    final parts = ClassParts(tree.rightPlace(_declarations.nodeOf(id)));
    final primary = parts.primary(tree);
    _check(id, file, [
      if (!primary.isNone) primary,
      ..._nodes(tree, parts.constants(tree)),
      ..._nodes(tree, parts.members(tree)),
    ]);
  }

  List<Node> _nodes(Tree tree, Place list) => [
    for (var i = 0; i < tree.count(list); i++) tree.itemNode(list, i),
  ];

  void _check(DeclarationId owner, SourceFile file, List<Node> declared) {
    final tree = file.tree;
    if (!tree.hasAnnotations) return;
    final lists = [
      for (final node in declared)
        for (final part in [node, ..._partsOf(tree, node)])
          if (tree.annotations(part) case final list when list != .none) list,
    ];
    if (lists.isEmpty) return;
    final body = Inference(
      _program,
      owner,
      source: file,
    ).inferAnnotations(lists);
    final expressions = ConstantExpressions(
      _program.constants,
      owner,
      body,
      source: file,
    );
    for (final list in lists) {
      _nodes(tree, list).forEach(expressions.inContext);
    }
  }

  /// The type parameters and the parameters of a declaration.
  List<Node> _partsOf(Tree tree, Node node) {
    final place = tree.rightPlace(node);
    switch (tree.kind(node)) {
      case .function:
        final parts = FunctionParts(place);
        return [
          ..._nodes(tree, parts.typeParameters(tree)),
          ..._nodes(tree, parts.parameters(tree)),
        ];
      case .constructor:
        return _nodes(tree, ConstructorParts(place).parameters(tree));
      case .classLike || .mixin || .enumeration || .extensionType || .extension:
        return _nodes(tree, ClassParts(place).typeParameters(tree));
      case .alias:
        return _nodes(tree, tree.placeAt(place, 0));
      default:
        return const [];
    }
  }
}
