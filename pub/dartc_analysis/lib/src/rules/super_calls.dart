import 'package:dartc_syntax/dartc_syntax.dart';

import '../declarations.dart';
import '../ids.dart';
import '../program.dart';

/// Tells which members mixins call of the class that they are applied to.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L6094-L6109)
final class SuperCalls(final Program _program) {
  Declarations get _declarations => _program.declarations;
  final _known = <ClassId, Set<int>>{};

  /// The keys of the members that [mixin] calls with `super`.
  Set<int> of(ClassId mixin) => _known[mixin] ??= () {
    final keys = <int>{}, library = _declarations.libraryOf(mixin);
    final tree = _declarations.fileOf(mixin).tree;
    void add(NameId name, Slot slot) =>
        keys.add(_declarations.keyOf(name, library, slot));

    /// Adds what a target of `super` calls, or what sets it.
    void addTarget(Node target, {required bool isSet}) {
      final kind = tree.kind(target);
      if (kind != .property && kind != .element ||
          tree.kind(tree.leftNode(target)) != .superExpression) {
        return;
      }
      kind == .property
          ? add(tree.rightName(target), isSet ? .set : .get)
          : add(isSet ? .indexSet : .indexGet, .get);
    }

    void see(Node node) {
      final kind = tree.kind(node), left = tree.leftNode(node);
      if (kind.isAssignment || kind.isIncrement) {
        addTarget(left, isSet: true);
        if (kind == .assign) {
          // Setting it does not read it.
          eachPart(
            tree,
            node,
            (part) => part == left ? eachPart(tree, part, see) : see(part),
          );
          return;
        }
      } else if (kind == .property || kind == .element) {
        addTarget(node, isSet: false);
      } else if (_program.operators[kind] case final name?
          when tree.kind(left) == .superExpression) {
        add(name, .get);
      }
      eachPart(tree, node, see);
    }

    for (final id in _declarations.inside(mixin)) {
      if (_declarations.kind(id) == .function) see(_declarations.nodeOf(id));
    }
    return keys;
  }();
}
