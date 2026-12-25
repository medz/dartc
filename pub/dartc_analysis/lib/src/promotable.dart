import 'package:dartc_syntax/dartc_syntax.dart';

import 'declarations.dart';
import 'ids.dart';
import 'libraries.dart';

/// Tells which fields can be known to have a better type than their own.
/// Those are private and final, and nothing in the library has the same name
/// and could give another value each time.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/flow-analysis.md#L60-L120)
final class Promotable(final Declarations _declarations) {
  /// The names that are spoilt in each library.
  final _spoilt = <Library, Set<NameId>>{};

  bool contains(DeclarationId id) {
    if (_declarations.kind(id) != .variable) return false;
    final library = _declarations.libraryOf(id), name = _declarations.name(id);
    return _isFixed(id) &&
        !_declarations.isStatic(id) &&
        _declarations.names.isPrivate(name) &&
        !(_spoilt[library] ??= _spoiltIn(library)).contains(name);
  }

  bool _isFixed(DeclarationId id) {
    final modifiers = _declarations.modifiers(id);
    return modifiers.has(.isFinal) && !modifiers.has(.external);
  }

  Set<NameId> _spoiltIn(Library library) {
    final spoilt = <NameId>{};
    for (
      var i = library.id.index + 1;
      i < _declarations.endOf(library.id);
      i++
    ) {
      final id = DeclarationId(i);
      final owner = _declarations.kind(_declarations.ownerOf(id));
      if (!owner.isClass || owner == .extensionType) continue;
      if (_declarations.isStatic(id)) continue;
      final isSpoiling = switch (_declarations.kind(id)) {
        .variable => !_isFixed(id),
        .function =>
          _declarations.modifiers(id).has(.getter) && !_isAbstract(id),
        _ => false,
      };
      if (isSpoiling) spoilt.add(_declarations.name(id));
    }
    return spoilt;
  }

  bool _isAbstract(DeclarationId id) {
    if (_declarations.modifiers(id).has(.external)) return false;
    final tree = _declarations.fileOf(id).tree;
    final parts = FunctionParts(tree.rightPlace(_declarations.nodeOf(id)));
    return tree.kind(parts.body(tree)) == .noBody;
  }
}
