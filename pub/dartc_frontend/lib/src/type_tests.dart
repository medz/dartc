part of '../dartc_frontend.dart';

/// A type witnessed by a value constructor. Tags are local to this compilation.
typedef _Witness = ({DartType type, int tag, bool freshList});

/// The borrowed address of a tag, followed by a list's length or a record's
/// fields. It serves a list literal in a library or a constant one, and a
/// value that is one of several records.
final class _Shapes(final List<_Witness> choices) implements _Kind {
  @override
  List<Lane> get lanes => const [.address];

  @override
  String get key => 'types[${choices.map((c) => c.tag).join(',')}]';

  _Shapes union(_Shapes other) => _Shapes(
    ({...choices, ...other.choices}.toList())
      ..sort((a, b) => a.tag.compareTo(b.tag)),
  );

  @override
  bool operator ==(Object other) => other is _Shapes && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// Whether two record types have as many positional fields and the same names.
bool _sameShape(RecordType a, RecordType b) =>
    a.positionalFields.length == b.positionalFields.length &&
    a.namedFields.length == b.namedFields.length &&
    a.namedFields.indexed.every((f) => f.$2.name == b.namedFields[f.$1].name);

/// Tests against types.
/// [Type test](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L17845-L17892)
extension on _Builder {
  _Typed _test(_Typed value, DartType type, {required bool inverted}) {
    final test = _hasType(value, type);
    return _boolean(inverted ? _define(_isZero(test)) : test);
  }

  /// Whether [value] is an instance of [type]. What the kind already says
  /// needs no test.
  /// [Extension type tests](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.3/extension-types/feature-specification.md#L1446-L1449)
  ValueId _hasType(_Typed value, DartType type) {
    type = scope.resolve(type).extensionTypeErasure;
    final kind = value.kind;
    if (_assignable(type, kind)) return _literal(1);
    final provider = library.typeProvider;
    bool fits(DartType own) => library.typeSystem.isSubtypeOf(own, type);
    // Not both null and the rest have the type, or it would be assignable.
    ValueId orNull(DartType present) {
      final absent = _define(IsNull(value.word));
      if (fits(provider.nullType)) return absent;
      return fits(present) ? _define(_isZero(absent)) : _literal(0);
    }

    switch (kind) {
      case _Value.managed:
        return _isGeneral(value.word, type);
      case _Instances():
        return _isInstance(value, kind, type);
      case _Numbers():
        return _anyOf(value.lanes.first, {
          if (kind.none) _Numbers.nullLane: fits(provider.nullType),
          if (kind.integer) _Numbers.integerLane: fits(provider.intType),
          if (kind.floating) _Numbers.floatingLane: fits(provider.doubleType),
        });
      case _Value.optionalString:
        return orNull(provider.stringType);
      case _Value.optionalBoolean:
        return orNull(provider.boolType);
      case _Record():
        return _isRecord(value, kind, type);
      case _Shapes():
        return _anyOf(_define(ReadCell(value.word, 0)), {
          for (final c in kind.choices) c.tag: fits(c.type),
        });
      // A function is an instance of its function type and Function only.
      case _Functions() when type is! FunctionType:
      case _ListOf() || _Invocation():
        return _literal(0);
      default:
        if (_coreType(kind) == null) throw const _OutsideSlice();
        return _literal(0);
    }
  }

  /// An instance that can be of a class not known yet is tested by a
  /// function that is built when all are.
  ValueId _isInstance(_Typed value, _Instances kind, DartType type) {
    if (kind.types.isNotEmpty) {
      return _defer(
        (library: 'dartc:types', name: '${kind.key} is ${_typeKey(type)}'),
        [value],
        _Value.boolean,
        (f, words) => f._boolean(
          f._isInstance(
            words.single,
            _Instances(f.objects.all(kind), nullable: kind.nullable),
            type,
          ),
        ),
        throws: false,
      ).word;
    }
    ValueId matches() => _matchTags(
      [for (final c in kind.classes) c.tag],
      () => _define(ClassTag(value.word)),
      {
        for (final c in kind.classes)
          if (_isSubtype(c.type, type)) c.tag,
      },
    ).word;
    if (!kind.nullable) return matches();
    final none = library.typeSystem.isNullable(type);
    return _choose(
      _define(IsNull(value.word)),
      () => _flag(none),
      () => _boolean(matches()),
    ).word;
  }

  /// A record has the type if it has the shape and each field has its type.
  /// [Subtyping](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L517-L530)
  ValueId _isRecord(_Typed value, _Record kind, DartType type) {
    final own = kind.type;
    if (type is! RecordType || !_sameShape(type, own)) return _literal(0);
    final tests = [
      for (final (i, f) in [
        ...type.positionalFields,
        ...type.namedFields,
      ].indexed)
        _hasType(_fieldOf(value, i), f.type),
    ];
    return tests.reduce((a, b) => _define(IntAnd(a, b)));
  }

  /// Whether [word] is one of the keys of [answers] that say so. It is always
  /// one of the keys.
  ValueId _anyOf(ValueId word, Map<int, bool> answers) =>
      _matchTags(answers.keys.toList(), () => word, {
        for (final MapEntry(:key, :value) in answers.entries)
          if (value) key,
      }).word;

  _Typed _matchTags(
    List<int> tags,
    ValueId Function() readTag,
    Set<int> accepted,
  ) {
    if (accepted.isEmpty || accepted.length == tags.length) {
      return _flag(accepted.isNotEmpty);
    }
    if (accepted.length == 1) {
      return _boolean(
        _define(WordEquals(readTag(), _literal(accepted.single))),
      );
    }
    return _selectByTag(tags.length, readTag, (i) => tags[i], (lo, hi) {
      final yes = accepted.contains(tags[lo]);
      if (tags.getRange(lo + 1, hi).any((t) => accepted.contains(t) != yes)) {
        return null;
      }
      return _flag(yes);
    });
  }

  /// Whether a general word holds an instance of [type]. Only the closed
  /// program's classes can have instances, so the test lists every one.
  ValueId _isGeneral(ValueId value, DartType type) {
    if (!executable) throw const _OutsideSlice();
    if (type.isDartCoreObject) return _define(_isZero(_define(IsNull(value))));
    if (type is! InterfaceType && type is! NeverType) {
      throw const _OutsideSlice();
    }
    if (type is! InterfaceType || !objects.isOpen(type.element)) {
      return _isOneOf(value, type, objects.declared(type)?.classes ?? const []);
    }
    return _defer(
      (library: 'dartc:types', name: 'is ${_typeKey(type)}'),
      [.of(_Value.managed, value)],
      _Value.boolean,
      (f, words) => f._boolean(
        f._isOneOf(words.single.word, type, f.objects.within(_plain(type))),
      ),
      throws: false,
    ).word;
  }

  InterfaceType _plain(InterfaceType type) =>
      library.typeSystem.promoteToNonNull(type) as InterfaceType;

  ValueId _isOneOf(ValueId value, DartType type, List<_Class> classes) {
    final provider = library.typeProvider, tags = _tags;
    bool fits(DartType source) => library.typeSystem.isSubtypeOf(source, type);
    final accepted = [
      if (fits(provider.nullType)) tags.none,
      if (fits(provider.intType)) tags.integer,
      if (fits(provider.doubleType)) tags.floating,
      if (fits(provider.boolType)) tags.boolean,
      if (fits(provider.stringType)) ...[tags.narrow, tags.wide],
      for (final c in classes) c.tag,
    ];
    if (accepted.isEmpty) return _literal(0);
    final tag = _define(ValueTag(value, tags));
    ValueId matches(int t) => _define(WordEquals(tag, _literal(t)));
    return accepted.map(matches).reduce((a, b) => _define(IntAdd(a, b)));
  }
}
