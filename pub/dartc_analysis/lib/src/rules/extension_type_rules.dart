import 'package:dartc_syntax/dartc_syntax.dart';

import '../declarations.dart';
import '../headers.dart';
import '../ids.dart';
import '../libraries.dart';
import '../members.dart';
import '../program.dart';
import '../rewriting.dart';
import '../types.dart';
import '../variance.dart';

/// Finds extension types whose value, members or types above can not be.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.3/extension-types/feature-specification.md#L748-L971)
final class ExtensionTypeRules(final Program _program) {
  Types get _types => _program.types;
  Declarations get _declarations => _program.declarations;
  Headers get _headers => _program.headers;
  Members get _members => _program.members;

  void check(ClassId id) {
    final file = _declarations.fileOf(id), tree = file.tree;
    final parts = ClassParts(tree.rightPlace(_declarations.nodeOf(id)));
    final field = _checkPrimary(id, file, parts);
    _requireEnd(id);
    final self = _headers.thisType(id), value = _members.typeOf(field);
    _checkValue(id, field, value);
    final list = parts.interfaces(tree), above = _headers.interfacesOf(id);
    for (var i = 0; i < tree.count(list); i++) {
      final problem = _problemWith(self, value, above[i]);
      if (problem != null) file.failAt(tree.itemNode(list, i), problem);
    }
    _checkMembers(id);
    _checkConflicts(id, above);
  }

  /// Returns the variable that the parameter in the header stands for.
  DeclarationId _checkPrimary(ClassId id, SourceFile file, ClassParts parts) {
    final tree = file.tree, primary = parts.primary(tree);
    if (primary.isNone) {
      _declarations.fail(id, 'an extension type needs a field in its header');
    }
    final list = ConstructorParts(tree.rightPlace(primary)).parameters(tree);
    if (tree.count(list) != 1) {
      file.failAt(primary, 'an extension type needs exactly 1 field');
    }
    final parameter = tree.itemNode(list, 0);
    final modifiers = ParameterParts(tree.rightPlace(parameter))
        .modifiers(tree);
    if (modifiers.has(.isVar)) {
      file.failAt(parameter, 'representation field is final');
    }
    return _declarations
        .inside(id)
        .firstWhere((id) => _declarations.kind(id) == .variable);
  }

  // The value.

  /// Requires that the value of [id] is not one of [id] again.
  void _requireEnd(ClassId id) {
    final seen = <ClassId>{}, waiting = [id];
    while (waiting.isNotEmpty) {
      final next = waiting.removeLast();
      final field = _declarations
          .inside(next)
          .firstWhere(
            (id) => _declarations.kind(id) == .variable,
            orElse: () => .none,
          );
      if (field == .none) continue;
      for (final type in _extensionTypesIn(_members.typeOf(field))) {
        if (type == id) {
          _declarations.fail(id, 'representation type depends on itself');
        }
        if (seen.add(type)) waiting.add(type);
      }
    }
  }

  Set<ClassId> _extensionTypesIn(TypeId type) {
    final found = <ClassId>{};
    void see(TypeId type) {
      if (_isExtensionType(type)) found.add(_types.classOf(type));
      _types.mapParts(type, (part) {
        see(part);
        return part;
      });
    }

    see(type);
    return found;
  }

  bool _isExtensionType(TypeId type) =>
      _types.kind(type) == .interface &&
      _declarations.kind(_types.classOf(type)) == .extensionType;

  void _checkValue(ClassId id, DeclarationId field, TypeId type) {
    if (_program.algebra.subtypes.isBottom(type)) {
      _declarations.fail(field, 'representation type has no values');
    }
    final (first, count) = _headers.variablesOf(id);
    for (var i = 0; i < count; i++) {
      final variance = _types.varianceOf(VariableId(first.index + i), type);
      if (variance != .none && variance != .covariant) {
        _declarations.fail(
          field,
          'type parameter is not allowed in this position',
        );
      }
    }
  }

  // Types above.

  /// Why an extension type [self] with a [value] can not have [above] as a
  /// type above it, or null if it can.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.3/extension-types/feature-specification.md#L1228-L1295)
  String? _problemWith(TypeId self, TypeId value, TypeId above) {
    final subtypes = _program.algebra.subtypes;
    if (_isExtensionType(above)) {
      final other = _members.representationOf(above);
      return subtypes.isSubtype(value, other) ||
              subtypes.isSubtype(value, above)
          ? null
          : 'an extension type cannot be its own representation';
    }
    final type = _types.classOf(above), classes = _program.algebra.classes;
    if (type == classes.function || type == classes.record) {
      return 'not allowed as a supertype of an extension type';
    }
    return subtypes.isSubtype(value, above)
        ? null
        : 'representation type is not a ${_program.texts.of(above)}';
  }

  // Members.

  bool _isMember(DeclarationId id) => switch (_declarations.kind(id)) {
    .function || .variable => true,
    _ => false,
  };

  void _checkMembers(ClassId id) {
    final object = _headers.object;
    for (final own in _declarations.inside(id)) {
      if (!_isMember(own)) continue;
      final name = _declarations.name(own);
      final key = _declarations.keyOf(name, _declarations.libraryOf(id), .get);
      final other = _declarations.find(object, key);
      if (other != .none && !_declarations.isStatic(other)) {
        _declarations.fail(
          own,
          'every object already has a member with this name',
        );
      }
      final setter = _declarations.find(
        id,
        _declarations.keyOf(name, _declarations.libraryOf(id), .set),
      );
      if (setter != .none && _declarations.isMethod(own)) {
        final isLast = own.index > setter.index;
        _declarations.fail(
          isLast ? own : setter,
          'name is a method and a setter',
        );
      }
    }
  }

  /// Requires that each member comes from one place only.
  void _checkConflicts(ClassId id, List<TypeId> above) {
    final ofTypes = <int, DeclarationId>{}, ofClasses = <int, DeclarationId>{};
    for (final type in above) {
      for (final (key, member) in _membersOf(_types.classOf(type))) {
        if (_declarations.find(id, key) != .none ||
            _members.hides(id, key, member)) {
          continue;
        }
        final owner = _declarations.ownerOf(member);
        final isOfType = _declarations.kind(owner) == .extensionType;
        final own = isOfType ? ofTypes : ofClasses;
        final other = isOfType ? ofTypes[key] ?? ofClasses[key] : ofTypes[key];
        if (other != null && other != member) {
          final name = _program.names.text(_declarations.name(member));
          _declarations.fail(id, "'$name' is inherited from two supertypes");
        }
        // The types of what several classes have need one that fits to all.
        if (!isOfType) _members.find(id, key);
        own[key] = member;
      }
    }
  }

  /// The members of the instances of [type] with their keys.
  Iterable<(int, DeclarationId)> _membersOf(ClassId type) sync* {
    final seen = <int>{};
    for (final from in [
      type,
      ..._headers.supertypesOf(type).map(_types.classOf),
    ]) {
      for (final id in _declarations.inside(from)) {
        if (!_isMember(id) || _declarations.isStatic(id)) continue;
        for (final slot in const [Slot.get, Slot.set]) {
          final key = _declarations.keyOf(
            _declarations.name(id),
            _declarations.libraryOf(id),
            slot,
          );
          if (_declarations.find(from, key) != id || !seen.add(key)) continue;
          yield (key, _members.find(type, key));
        }
      }
    }
  }
}
