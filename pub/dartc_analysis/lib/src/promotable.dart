import 'package:dartc_syntax/dartc_syntax.dart';

import 'declarations.dart';
import 'ids.dart';
import 'libraries.dart';
import 'program.dart';

/// Tells which fields can be known to have a better type than their own.
/// Those are private and final, and nothing in the library has the same name
/// and could give another value each time.
final class Promotable(final Program _program) {
  Declarations get _declarations => _program.declarations;

  /// The names that are spoilt in each library.
  final _spoilt = <Library, Set<NameId>>{};

  bool contains(DeclarationId id) {
    final isFixed = switch (_declarations.kind(id)) {
      .variable => _isFixed(id),
      // Something else gives the value, which is looked at then.
      .function =>
        _declarations.modifiers(id).has(.getter) &&
            _declarations.isAbstract(id),
      _ => false,
    };
    final library = _declarations.libraryOf(id), name = _declarations.name(id);
    return isFixed &&
        library.version.hasFieldPromotion &&
        !_declarations.isStatic(id) &&
        _declarations.names.isPrivate(name) &&
        (_isRepresentation(id) ||
            !(_spoilt[library] ??= _spoiltIn(library)).contains(name));
  }

  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.3/extension-types/feature-specification.md#L766-L775)
  bool _isRepresentation(DeclarationId id) =>
      _declarations.kind(_declarations.ownerOf(id)) == .extensionType;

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
      final id = DeclarationId(i), kind = _declarations.kind(id);
      if (kind.isClass && kind != .extensionType) {
        spoilt.addAll(_forwardedIn(ClassId(i), library));
      }
      final owner = _declarations.kind(_declarations.ownerOf(id));
      if (!owner.isClass || owner == .extensionType) continue;
      if (_declarations.isStatic(id)) continue;
      final isSpoiling = switch (_declarations.kind(id)) {
        .variable => !_isFixed(id),
        .function =>
          _declarations.modifiers(id).has(.getter) &&
              !_declarations.isAbstract(id),
        _ => false,
      };
      if (isSpoiling) spoilt.add(_declarations.name(id));
    }
    return spoilt;
  }

  /// The private names of [library] for which `noSuchMethod` of the class [type]
  /// can give any value.
  Iterable<NameId> _forwardedIn(ClassId type, Library library) sync* {
    if (_declarations.isAbstractClass(type)) return;
    final headers = _program.headers, members = _program.members;
    final handler = members.findImplementation(
      type,
      _declarations.keyOf(_program.names.add('noSuchMethod'), library, .get),
    );
    if (_declarations.ownerOf(handler) == headers.object) return;
    for (final owner in [
      type,
      for (final above in headers.supertypesOf(type))
        _program.types.classOf(above),
    ]) {
      if (_declarations.libraryOf(owner) != library) continue;
      for (final id in _declarations.inside(owner)) {
        final name = _declarations.name(id);
        if (!_program.names.isPrivate(name) || _declarations.isMethod(id)) {
          continue;
        }
        final key = _declarations.keyOf(name, library, .get);
        if (_declarations.find(owner, key) == id &&
            members.findImplementation(type, key) == .none) {
          yield name;
        }
      }
    }
  }
}
