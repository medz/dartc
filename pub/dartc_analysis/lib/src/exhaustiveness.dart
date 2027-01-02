import 'closures.dart';
import 'constraints.dart';
import 'declarations.dart';
import 'ids.dart';
import 'libraries.dart';
import 'program.dart';
import 'rewriting.dart';
import 'spaces.dart';
import 'subtypes.dart';
import 'types.dart';

/// Spaces that are still to be looked at, one behind the other.
final class const _Rest(final List<Space> first, final _Rest? next);

/// Tells whether cases match all values of a type, as the code of a library
/// sees them.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/patterns/exhaustiveness.md#L772-L1212)
final class Exhaustiveness(final Program _program, final SourceFile _file) {
  Types get _types => _program.types;
  Subtypes get _subtypes => _program.runTime.subtypes;
  Closures get _closures => _program.runTime.closures;
  Declarations get _declarations => _program.declarations;

  /// Whether each value of [type] is in one of the [cases].
  bool isCovered(TypeId type, List<Space> cases) =>
      _isExhaustive(_Rest([Space(erased(type))], null), [_Rest(cases, null)]);

  bool _isExhaustive(_Rest? value, List<_Rest?> cases) {
    if (value == null) return cases.isNotEmpty;
    final firsts = [for (final one in cases) ...one!.first];
    for (final space in value.first) {
      if (!_isMatched(space, firsts, value.next, cases)) return false;
    }
    return true;
  }

  bool _isMatched(
    Space space,
    List<Space> firsts,
    _Rest? rest,
    List<_Rest?> cases,
  ) {
    // If all cases match all of it, there is nothing in its parts to tell.
    final isTold =
        firsts.isNotEmpty &&
        firsts.every(
          (own) => own.isWhole && _subtypes.isSubtype(space.type, own.type),
        );
    final parts = isTold ? null : _parted(space, firsts);
    if (parts == null) return _filtered(space, rest, cases);
    if (parts.every((part) => _isMatched(part, firsts, rest, cases))) {
      return true;
    }
    // The cases can have the type parameter, and not only its bound.
    final isVariable = switch (_types.kind(space.type)) {
      .variable || .promoted => true,
      _ => false,
    };
    if (!isVariable) return false;
    if (_filtered(space, rest, cases)) return true;
    return _subtypes.canBeNull(space.type) &&
        [_present(space.type), TypeId.nullType].every(
          (type) =>
              _isMatched(Space(type, parts: space.parts), firsts, rest, cases),
        );
  }

  /// Goes on with the cases that match all of [space], and then their parts.
  bool _filtered(Space space, _Rest? rest, List<_Rest?> cases) {
    final matching = <(Space, _Rest?)>[];
    for (final one in cases) {
      for (final own in one!.first) {
        if (_isWithin(space, own)) matching.add((own, one.next));
      }
    }
    final keys = {
      ...space.parts.keys,
      for (final (own, _) in matching) ...own.parts.keys,
    };
    _Rest? unpacked(Space own, _Rest? next) => keys.fold(
      next,
      (next, key) => _Rest(own.parts[key] ?? [_wholeOf(own.type, key)], next),
    );
    return _isExhaustive(unpacked(space, rest), [
      for (final (own, next) in matching) unpacked(own, next),
    ]);
  }

  bool _isWithin(Space a, Space b) =>
      _subtypes.isSubtype(a.type, b.type) &&
      _isRestricted(a.restriction, b.restriction);

  static bool _isRestricted(Restriction a, Restriction b) => switch ((a, b)) {
    (_, Unrestricted()) => true,
    (OnlyConstant(:final value), OnlyConstant(value: final other)) =>
      value == other,
    (
      OnlyLength(:final length),
      OnlyLength(length: final least, hasRest: true),
    ) =>
      length >= least,
    (OnlyLength(hasRest: true), OnlyLength()) => false,
    (OnlyLength(:final length), OnlyLength(length: final other)) =>
      length == other,
    _ => false,
  };

  /// All that the part [key] of a value of [type] can be.
  Space _wholeOf(TypeId type, SpaceKey key) {
    final own = switch (key) {
      MemberKey(:final name, :final of) =>
        _program.lookup
            .find(of == TypeId.none ? type : of, name, .get, _file)
            .type,
      ElementKey() => _elementOf(type),
      RestKey() => type,
    };
    return Space(
      own == TypeId.none ? _program.headers.objectOrNull : erased(own),
    );
  }

  TypeId _elementOf(TypeId type) {
    final list = _types.kind(type) == .interface
        ? _program.runTime.classes.supertypeOf(type, _program.headers.list)
        : TypeId.none;
    return list == TypeId.none
        ? _program.headers.objectOrNull
        : _types.arguments(list).single;
  }

  /// The spaces with what is in one of [all] and in one of [others].
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/patterns/exhaustiveness.md#L602-L651)
  List<Space> intersection(List<Space> all, List<Space> others) => [
    for (final a in all)
      for (final b in others) ?_common(a, b),
  ];

  /// The parts of [space] without null, which only a type with null has.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/patterns/exhaustiveness.md#L469-L480)
  List<Space> withoutNull(Space space) {
    final type = _present(space.type);
    final own = Space(type, restriction: space.restriction, parts: space.parts);
    if (_subtypes.isObject(type)) return [own];
    return [
      for (final part in _parted(own, const []) ?? const <Space>[])
        ...withoutNull(part),
    ];
  }

  /// [type] without null, if one type can tell that.
  TypeId _present(TypeId type) {
    final own = _subtypes.nonNull(type);
    return switch (_types.kind(own)) {
      .variable || .promoted when _subtypes.canBeNull(own) => _types.promoted(
        _types.variableOf(own),
        _program.headers.objectType,
      ),
      _ => own,
    };
  }

  Space? _common(Space a, Space b) {
    final TypeId type;
    if (_subtypes.isSubtype(a.type, b.type)) {
      type = a.type;
    } else if (_subtypes.isSubtype(b.type, a.type)) {
      type = b.type;
    } else {
      return null;
    }
    final Restriction restriction;
    if (_isRestricted(a.restriction, b.restriction)) {
      restriction = a.restriction;
    } else if (_isRestricted(b.restriction, a.restriction)) {
      restriction = b.restriction;
    } else {
      return null;
    }
    return Space(
      type,
      restriction: restriction,
      parts: {
        ...a.parts,
        for (final MapEntry(:key, :value) in b.parts.entries)
          key: switch (a.parts[key]) {
            final own? => intersection(own, value),
            null => value,
          },
      },
    );
  }

  // Parts of types.

  /// The spaces that are [space] together, or null if it is one of its own.
  List<Space>? _parted(Space space, List<Space> cases) {
    if (space.restriction is! Unrestricted) return null;
    final type = space.type, types = _partsOf(type);
    if (types != null) {
      return [for (final part in types) Space(part, parts: space.parts)];
    }
    if (_types.kind(type) != .interface) return null;
    return _constantsOf(space) ?? _lengthsOf(space, cases);
  }

  List<TypeId>? _partsOf(TypeId type) {
    switch (_types.kind(type)) {
      case .variable || .promoted:
        return [erased(_program.lookup.interfaceOf(type))];
      case .never:
        return const [];
      case .dynamicType || .voidType:
        return [_program.headers.objectType, TypeId.nullType];
      case .nullable:
        return [erased(_types.partOf(type)), TypeId.nullType];
      case .futureOr:
        final part = _types.partOf(type);
        return [
          _types.interface(_program.headers.future, [part]),
          erased(part),
        ];
      case .interface:
        final id = _types.classOf(type);
        final isSealed = _declarations.modifiers(id).has(.sealed);
        return isSealed ? _program.sealed.partsOf(type, _widest(type)) : null;
      default:
        return null;
    }
  }

  List<Space>? _constantsOf(Space space) {
    final type = space.type, id = _types.classOf(type);
    if (id == _program.coreClass('bool')) {
      return [
        for (final value in const [true, false])
          Space(type, restriction: OnlyConstant(value), parts: space.parts),
      ];
    }
    if (_declarations.kind(id) != .enumeration) return null;
    final widest = _widest(type), members = _program.members;
    return [
      for (final constant in _program.sealed.constantsOf(id))
        if (members.typeOf(constant) case final own
            when _subtypes.isSubtype(own, widest))
          Space(
            own,
            restriction: OnlyConstant(constant.index),
            parts: space.parts,
          ),
    ];
  }

  /// The lengths of lists that the [cases] can tell from each other.
  List<Space>? _lengthsOf(Space space, List<Space> cases) {
    final headers = _program.headers;
    if (headers.supertypeOf(space.type, headers.list) == TypeId.none) {
      return null;
    }
    if (!cases.any((own) => own.restriction is OnlyLength)) return null;
    var first = 0, last = 0;
    for (final own in cases) {
      for (final key in own.parts.keys) {
        if (key case ElementKey(:final index, :final isFromEnd)) {
          if (isFromEnd && index > last) last = index;
          if (!isFromEnd && index >= first) first = index + 1;
        }
      }
    }
    return [
      for (var i = 0; i <= first + last; i++)
        Space(
          space.type,
          restriction: OnlyLength(i, hasRest: i == first + last),
          parts: space.parts,
        ),
    ];
  }

  // Types.

  TypeId erased(TypeId type) => _program.members.erased(type);

  /// [type] where the bounds stand in the place of the type parameters.
  TypeId _widest(TypeId type) {
    if (!_types.isOpen(type)) return type;
    switch (_types.kind(type)) {
      case .variable || .promoted:
        return _closed(_program.lookup.interfaceOf(type));
      case .function:
        return _closed(type);
      default:
        return _types.mapParts(type, _widest);
    }
  }

  TypeId _closed(TypeId type) =>
      _closures.greatestWithout(type, const VariableId(0), 1 << 30);
}

/// What the types with a fixed set of values below them are made of.
final class Sealed(final Program _program) {
  Types get _types => _program.types;
  Declarations get _declarations => _program.declarations;

  final _below = <ClassId, List<ClassId>>{};
  final _constants = <ClassId, List<DeclarationId>>{};

  /// The values of the enum [id].
  List<DeclarationId> constantsOf(ClassId id) => _constants[id] ??= [
    for (final member in _membersOf(id))
      if (_declarations.kind(member) == .constant) member,
  ];

  Iterable<DeclarationId> _membersOf(DeclarationId owner) sync* {
    var id = DeclarationId(owner.index + 1);
    while (id.index < _declarations.endOf(owner)) {
      yield id;
      id = DeclarationId(_declarations.endOf(id));
    }
  }

  /// The classes that are directly below the sealed class [id].
  List<ClassId> _classesBelow(ClassId id) => _below[id] ??= [
    for (final other in _membersOf(_declarations.libraryOf(id).id))
      if (_declarations.kind(other).isClass &&
          _declarations.kind(other) != .extensionType &&
          _program.headers
              .directlyAbove(ClassId(other.index))
              .any((above) => _types.classOf(above) == id))
        ClassId(other.index),
  ];

  /// The types directly below [type], which is sealed. A value of [type] is one
  /// of [widest], too.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/patterns/exhaustiveness.md#L937-L989)
  List<TypeId> partsOf(TypeId type, TypeId widest) => [
    for (final id in _classesBelow(_types.classOf(type)))
      ?_partOf(id, type, widest),
  ];

  TypeId? _partOf(ClassId id, TypeId type, TypeId widest) {
    final headers = _program.headers;
    final (_, count) = headers.variablesOf(id);
    if (count == 0) {
      final own = headers.thisType(id);
      return _program.runTime.subtypes.isSubtype(own, widest) ? own : null;
    }
    final (first, variables) = _program.renewed(id);
    final open = headers.typeOf(id, variables);
    if (!_matches(first, count, open, widest)) return null;
    final constraints = Constraints(_program.runTime, first, count)
      ..match(open, type);
    final solved = constraints.solve(List.filled(count, TypeId.unknown));
    final above = _program.runTime.classes.supertypeOf(
      open,
      _types.classOf(type),
    );
    final defaults = headers.defaultsOf(id);
    final arguments = [
      for (final (index, variable) in variables.indexed)
        _isBelow(above, variable) ? solved[index] : defaults[index],
    ];
    return _program.members.erased(headers.typeOf(id, arguments));
  }

  bool _matches(VariableId first, int count, TypeId open, TypeId widest) =>
      Constraints(_program.runTime, first, count).match(open, widest);

  /// Whether [variable] is only where a type below the wanted one makes the
  /// whole type one below, too.
  bool _isBelow(TypeId type, TypeId variable) {
    if (!_types.isOpen(type) || type == variable) return true;
    if (_types.kind(type) != .function) {
      var isBelow = true;
      _types.mapParts(type, (part) {
        isBelow = isBelow && _isBelow(part, variable);
        return part;
      });
      return isBelow;
    }
    var isFree = true;
    _types.eachVariable(type, (own) {
      if (_types.variable(own) == variable) isFree = false;
    });
    return isFree;
  }
}
