import 'package:dartc_syntax/dartc_syntax.dart';

import '../declarations.dart';
import '../ids.dart';
import '../program.dart';

/// Tells which parameters of members have to be checked when they are called,
/// since `covariant` is written for them or for those above.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L2486-L2600)
final class Covariance(final Program _program) {
  Declarations get _declarations => _program.declarations;
  final _known = <DeclarationId, Set<int>>{};

  /// What stands for the named parameter [name] in a set of parameters. A
  /// positional one has its index there.
  static int named(NameId name) => ~name.index;

  /// The parameters of the instance member [id] with this [slot].
  Set<int> of(DeclarationId id, Slot slot) {
    if (slot == .get && !_declarations.isMethod(id)) return const {};
    return _known[id] ??= {..._written(id), ..._inherited(id, slot)};
  }

  Iterable<int> _inherited(DeclarationId id, Slot slot) sync* {
    final key = _declarations.keyOf(
      _declarations.name(id),
      _declarations.libraryOf(id),
      slot,
    );
    final owner = ClassId(_declarations.ownerOf(id).index);
    for (final above in _program.headers.directlyAbove(owner)) {
      final other = _program.members.find(_program.types.classOf(above), key);
      if (other != .none) yield* of(other, slot);
    }
  }

  Iterable<int> _written(DeclarationId id) sync* {
    if (_declarations.kind(id) != .function) {
      if (_declarations.modifiers(id).has(.covariant)) yield 0;
      return;
    }
    final tree = _declarations.fileOf(id).tree;
    final parts = FunctionParts(tree.rightPlace(_declarations.nodeOf(id)));
    final list = parts.parameters(tree);
    for (var i = 0; i < tree.count(list); i++) {
      final node = tree.itemNode(list, i);
      final modifiers = ParameterParts(tree.rightPlace(node)).modifiers(tree);
      if (!modifiers.has(.covariant)) continue;
      yield modifiers.has(.named) ? named(tree.leftName(node)) : i;
    }
  }
}
