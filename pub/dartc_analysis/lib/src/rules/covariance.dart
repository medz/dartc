import 'package:dartc_syntax/dartc_syntax.dart';

import '../declarations.dart';
import '../ids.dart';
import '../program.dart';

/// Tells which parameters of members have to be checked when they are called,
/// since `covariant` is written for them or for those above.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L2488-L2602)
final class Covariance(final Program _program) {
  Declarations get _declarations => _program.declarations;
  final _known = <DeclarationId, Set<int>>{};

  /// What stands for the named parameter [name] in a set of parameters. A
  /// positional one has its index there.
  static int named(NameId name) => ~name.index;

  /// The parameters of the instance member [id] with this [slot].
  Set<int> of(DeclarationId id, Slot slot) {
    if (slot == .get && !_declarations.isMethod(id)) return const {};
    return _known[id] ??= inside(
      [_program.headers.thisType(_declarations.ownerOf(id))],
      _declarations.keyOf(
        _declarations.name(id),
        _declarations.libraryOf(id),
        slot,
      ),
    );
  }

  /// The parameters of the member of [key] in the interfaces of [types]. It is
  /// enough if one of all types above says so, whichever has the best type.
  Set<int> inside(Iterable<TypeId> types, int key) => {
    for (final type in types)
      for (final t in [
        type,
        ..._program.headers.supertypesOf(_program.types.classOf(type)),
      ])
        ..._declared(_program.types.classOf(t), key),
  };

  Iterable<int> _declared(ClassId type, int key) {
    final own = _declarations.find(type, key);
    final isFree =
        own == .none ||
        _declarations.isStatic(own) ||
        key & 3 == Slot.get.index && !_declarations.isMethod(own);
    return isFree ? const [] : _written(own);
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
