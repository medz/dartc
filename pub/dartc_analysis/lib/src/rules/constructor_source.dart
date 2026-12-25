import 'package:dartc_syntax/dartc_syntax.dart';

import '../ids.dart';
import '../libraries.dart';
import '../program.dart';

/// A constructor with its parts, and those in the body of the class if it is
/// in the header.
final class ConstructorSource(final Program _program, final DeclarationId id) {
  late final SourceFile file = _program.declarations.fileOf(id);
  Tree get tree => file.tree;
  late final _parts = ConstructorParts(
    tree.rightPlace(_program.declarations.nodeOf(id)),
  );

  late final Modifiers modifiers = _parts.modifiers(tree);
  Node get target => _parts.target(tree);
  bool get isGenerative => !modifiers.has(.factory);

  late final List<Node> parameters = _all(_parts.parameters(tree));
  late final List<Node> _others = _bodiesAround();

  late final List<Node> initializers = [
    ..._all(_parts.initializers(tree)),
    for (final body in _others) ..._all(tree.leftPlace(body)),
  ];

  late final List<Node> bodies = [
    for (final body in [
      _parts.body(tree),
      for (final other in _others) tree.rightNode(other),
    ])
      if (!body.isNone && tree.kind(body) != .noBody) body,
  ];

  /// What calls another constructor of the class, or none.
  late final Node forwarded = initializers.firstWhere(
    (node) => tree.kind(node) == .thisInitializer,
    orElse: () => .none,
  );

  List<Node> _bodiesAround() {
    if (!modifiers.has(.primary)) return const [];
    final declarations = _program.declarations;
    final node = declarations.nodeOf(declarations.ownerOf(id));
    return [...ClassParts(tree.rightPlace(node)).primaryBodies(tree)];
  }

  List<Node> _all(Place list) => [
    for (var i = 0; i < tree.count(list); i++) tree.itemNode(list, i),
  ];
}
