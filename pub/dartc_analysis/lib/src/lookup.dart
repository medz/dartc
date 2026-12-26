import 'package:dartc_syntax/dartc_syntax.dart';

import 'constraints.dart';
import 'declarations.dart';
import 'ids.dart';
import 'libraries.dart';
import 'program.dart';
import 'rewriting.dart';
import 'types.dart';

/// How a member is reached.
enum MemberKind() {
  none,

  /// By its name, when the program runs.
  dynamicMember,

  /// A field of a record.
  field,

  /// The function itself, by the name `call`.
  call,

  /// A member of the instance.
  instance,

  /// A member of an extension.
  extension,

  /// A member of a class, an extension or a library.
  static;

  bool get isFound => this != none;
}

/// What a name means behind a value.
final class const Member(
  final MemberKind kind,
  final TypeId type, {
  final DeclarationId id = .none,

  /// The type arguments of the extension.
  final List<TypeId> arguments = const [],
}) {
  static const none = Member(.none, TypeId.none);
}

/// Finds the members of values by the types of those.
final class Lookup(final Program _program) {
  Types get _types => _program.types;
  Declarations get _declarations => _program.declarations;

  /// The extensions that can be used in each [SourceFile.scope], by the name of a member
  /// and then in the order of the source.
  final _extensions = <SourceFile, Map<NameId, List<DeclarationId>>>{};

  Map<NameId, List<DeclarationId>> _extensionsIn(SourceFile file) =>
      _extensions[file.scope] ??= () {
        final all = <NameId, List<DeclarationId>>{};
        for (final id in _program.scopes.extensionsIn(file.scope)) {
          final names = <NameId>{};
          var member = DeclarationId(id.index + 1);
          while (member.index < _declarations.endOf(id)) {
            if (!_declarations.isStatic(member)) {
              names.add(_declarations.name(member));
            }
            member = DeclarationId(_declarations.endOf(member));
          }
          for (final name in names) {
            (all[name] ??= []).add(id);
          }
        }
        return all;
      }();

  /// The type that says which members a value of [type] has.
  TypeId interfaceOf(TypeId type) {
    var known = type;
    while (true) {
      switch (_types.kind(known)) {
        case .variable:
          known = _types.boundOf(_types.variableOf(known));
        case .promoted:
          known = _types.promotionOf(known);
        default:
          return known;
      }
    }
  }

  /// The member [name] of a value of [target], in the code of [file].
  Member find(TypeId target, NameId name, Slot slot, SourceFile file) {
    final library = file.library;
    final known = interfaceOf(target);
    final own = _own(known, name, slot, library);
    if (own.kind.isFound) return own;
    if (_hasOther(known, name, slot, library)) return .none;
    return _extension(target, name, slot, file);
  }

  /// Whether the other one of a getter and a setter is there, which hides
  /// those of extensions, too.
  bool _hasOther(TypeId known, NameId name, Slot slot, Library library) =>
      _own(known, name, slot == .get ? .set : .get, library).kind.isFound;

  Member _own(TypeId known, NameId name, Slot slot, Library library) {
    switch (_types.kind(known)) {
      case .dynamicType:
        final own = _ofObject(name, slot, library);
        return own.kind.isFound
            ? own
            : const Member(.dynamicMember, TypeId.dynamicType);
      case .never:
        final own = _ofObject(name, slot, library);
        return own.kind.isFound && _names.isWord(name)
            ? own
            : const Member(.dynamicMember, TypeId.never);
      case .function when name == .call && slot == .get:
        return Member(.call, known);
      case .function:
        return _of(
          _types.interface(_program.headers.function),
          name,
          slot,
          library,
        );
      case .record:
        final field = slot == .get ? _field(known, name) : TypeId.none;
        if (field != TypeId.none) return Member(.field, field);
        return _of(
          _types.interface(_program.headers.record),
          name,
          slot,
          library,
        );
      case .interface when _types.classOf(known) == _program.headers.function:
        return name == .call
            ? const Member(.dynamicMember, TypeId.dynamicType)
            : _of(known, name, slot, library);
      case .interface:
        return _of(known, name, slot, library);
      default:
        return _ofObject(name, slot, library);
    }
  }

  Names get _names => _program.names;

  Member _of(TypeId type, NameId name, Slot slot, Library library) {
    final key = _declarations.keyOf(name, library, slot);
    final owner = _types.classOf(type);
    final id = _program.members.find(owner, key);
    if (id != .none) {
      return Member(
        .instance,
        _program.members.typeFound(type, key, id),
        id: id,
      );
    }
    return owner == _program.headers.object
        ? .none
        : _ofObject(name, slot, library);
  }

  Member _ofObject(NameId name, Slot slot, Library library) =>
      _of(_program.headers.objectType, name, slot, library);

  TypeId _field(TypeId record, NameId name) {
    for (var i = 0; i < _types.namedFields(record); i++) {
      final field = _types.namedField(record, i);
      if (field.name == name) return field.type;
    }
    final text = _names.text(name);
    if (!text.startsWith(r'$')) return TypeId.none;
    final index = (int.tryParse(text.substring(1)) ?? 0) - 1;
    return index >= 0 && index < _types.positionalFields(record)
        ? _types.typeAt(record, index)
        : TypeId.none;
  }

  // Extensions.

  /// The member of the extension for [target] that is the most specific one.
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.7/static-extension-methods/feature-specification.md#L252-L274)
  Member _extension(TypeId target, NameId name, Slot slot, SourceFile file) {
    final library = file.library;
    final found = <({DeclarationId id, List<TypeId> arguments, TypeId on})>[];
    for (final id in _extensionsIn(file)[name] ?? const <DeclarationId>[]) {
      if (_names.isPrivate(name) && _declarations.libraryOf(id) != library) {
        continue;
      }
      final arguments = argumentsFor(id, target);
      if (arguments == null) continue;
      found.add((id: id, arguments: arguments, on: _onType(id, arguments)));
    }
    for (final one in found) {
      if (found.every((other) => one == other || _isBetter(one, other))) {
        return memberOf(one.id, one.arguments, name, slot, library);
      }
    }
    return .none;
  }

  TypeId _onType(DeclarationId extension, List<TypeId> arguments) =>
      _types.substitute(
        _program.headers.extendedBy(extension),
        _program.headers.variablesOf(extension).$1,
        arguments,
      );

  bool _isBetter(
    ({DeclarationId id, List<TypeId> arguments, TypeId on}) a,
    ({DeclarationId id, List<TypeId> arguments, TypeId on}) b,
  ) {
    final isSystem = _declarations.libraryOf(a.id).isSystem;
    if (isSystem != _declarations.libraryOf(b.id).isSystem) return !isSystem;
    final subtypes = _program.algebra.subtypes;
    if (!subtypes.isSubtype(a.on, b.on)) return false;
    if (!subtypes.isSubtype(b.on, a.on)) return true;
    final headers = _program.headers;
    final ownDefault = _onType(a.id, headers.defaultsOf(a.id));
    final otherDefault = _onType(b.id, headers.defaultsOf(b.id));
    return subtypes.isSubtype(ownDefault, otherDefault) &&
        !subtypes.isSubtype(otherDefault, ownDefault);
  }

  /// The type arguments that [extension] has for a value of [target], or null
  /// if it is for others.
  List<TypeId>? argumentsFor(DeclarationId extension, TypeId target) {
    final (first, count) = _program.headers.variablesOf(extension);
    final on = _program.headers.extendedBy(extension);
    final subtypes = _program.algebra.subtypes;
    if (count == 0) return subtypes.isSubtype(target, on) ? const [] : null;
    // Inside of the extension, its own type parameters can be in the type of
    // the value, too.
    final (own, variables) = _program.renewed(extension);
    final constraints = Constraints(_program.algebra, own, count);
    if (!constraints.match(target, _types.substitute(on, first, variables))) {
      return null;
    }
    final arguments = constraints.solve(List.filled(count, TypeId.unknown));
    for (var i = 0; i < count; i++) {
      final bound = _types.boundOf(VariableId(first.index + i));
      final own = _types.substitute(bound, first, arguments);
      if (!subtypes.isSubtype(arguments[i], own)) return null;
    }
    return subtypes.isSubtype(target, _onType(extension, arguments))
        ? arguments
        : null;
  }

  /// The member [name] of an [extension] with these type [arguments].
  Member memberOf(
    DeclarationId extension,
    List<TypeId> arguments,
    NameId name,
    Slot slot,
    Library library,
  ) {
    final key = _declarations.keyOf(name, library, slot);
    final id = _declarations.find(extension, key);
    if (id == .none || _declarations.isStatic(id)) return .none;
    final (first, _) = _program.headers.variablesOf(extension);
    final type = _program.members.typeOf(id);
    return Member(
      .extension,
      _types.substitute(type, first, arguments),
      id: id,
      arguments: arguments,
    );
  }
}
