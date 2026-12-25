import 'package:dartc_syntax/dartc_syntax.dart';

import 'constants/constant_expressions.dart';
import 'ids.dart';
import 'inference.dart';
import 'libraries.dart';
import 'program.dart';

/// The values of the annotations in a program.
final class Annotations(final Program _program) {
  final _known = <DeclarationId, List<ConstantId>>{};

  /// Those of the declaration [id].
  List<ConstantId> of(DeclarationId id) => _known[id] ??= () {
    if (id.isNone) return const <ConstantId>[];
    final file = _program.declarations.fileOf(id);
    return file.tree.hasAnnotations
        ? before(file, _program.declarations.ownerOf(id), _behind(id))
        : const <ConstantId>[];
  }();

  /// Fails for the annotation of [id] at [index].
  Never fail(DeclarationId id, int index, String message) {
    final file = _program.declarations.fileOf(id), tree = file.tree;
    final list = tree.annotations(_behind(id));
    file.failAt(tree.itemNode(list, index), message);
  }

  /// What the annotations of [id] are in front of.
  Node _behind(DeclarationId id) {
    final tree = _program.declarations.fileOf(id).tree;
    final node = _program.declarations.nodeOf(id);
    return tree.kind(node) == .variable ? _listOf(tree, node) : node;
  }

  /// Those in front of [node], which is directly in [owner].
  List<ConstantId> before(SourceFile file, DeclarationId owner, Node node) {
    final tree = file.tree, list = tree.annotations(node);
    if (list == .none) return const [];
    final body = Inference(
      _program,
      owner,
      source: file,
    ).inferAnnotations([list]);
    final expressions = ConstantExpressions(
      _program.constants,
      owner,
      body,
      source: file,
    );
    return [
      for (var i = 0; i < tree.count(list); i++)
        expressions.inContext(tree.itemNode(list, i)),
    ];
  }

  /// What declares [variable] together with those beside it.
  Node _listOf(Tree tree, Node variable) {
    for (var i = variable.index + 1; ; i++) {
      final node = Node(i);
      if (tree.kind(node) != .variables) continue;
      final list = tree.rightPlace(node);
      for (var j = 0; j < tree.count(list); j++) {
        if (tree.itemNode(list, j) == variable) return node;
      }
    }
  }
}
