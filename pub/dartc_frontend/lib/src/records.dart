part of '../dartc_frontend.dart';

/// Whether two values are equal, or identical.
typedef _Sameness = ValueId Function(_Typed left, _Typed right);

/// Records, held as the lanes of their fields.
extension on _Builder {
  _Typed _recordLiteral(RecordLiteral literal) {
    if (literal.isConst) {
      return _constant(literal.computeConstantValue()?.value);
    }
    final type = literal.staticType as RecordType;
    final kind = _declared(type);
    if (kind is! _Record) throw const _OutsideSlice();
    final positional = <_Typed>[], named = <String, _Typed>{};
    for (final field in literal.fields) {
      final expression = field.fieldExpression;
      if (field is RecordLiteralNamedField) {
        final name = field.name.lexeme;
        final own = type.namedFields.firstWhere((f) => f.name == name);
        named[name] = _evaluated(expression, own.type);
      } else {
        final own = type.positionalFields[positional.length];
        positional.add(_evaluated(expression, own.type));
      }
    }
    final values = [...positional, for (final name in kind.names) named[name]!];
    return _record(kind, (i) => _as(values[i], kind.fields[i]));
  }

  /// A record of [kind], whose fields have the kinds that it names.
  _Typed _record(_Record kind, _Typed Function(int index) field) =>
      _Typed(kind, [
        if (kind._flagged) _literal(1),
        for (var i = 0; i < kind.fields.length; i++) ...field(i).lanes,
      ]);

  _Typed _asRecord(_Typed value, _Record from, _Record to) {
    if (from.shape != to.shape) return _excluded(value, to);
    return _Typed(to, [
      if (to._flagged) from._flagged ? value.lanes.first : _literal(1),
      for (final (i, kind) in to.fields.indexed)
        ..._as(_fieldOf(value, i), kind).lanes,
    ]);
  }

  _Typed _fieldOf(_Typed record, int index) {
    final kind = record.kind as _Record;
    final words = kind._flagged ? record.lanes.sublist(1) : record.lanes;
    return _typed(kind.fields, words)[index];
  }

  _Typed? _recordProperty(_Typed record, String name) {
    final kind = record.kind as _Record;
    final at = kind.names.indexOf(name);
    if (at >= 0) return _fieldOf(record, kind.positional + at);
    for (var i = 0; i < kind.positional; i++) {
      if (name == '\$${i + 1}') return _fieldOf(record, i);
    }
    return null;
  }

  /// The members of Record, which use those of the fields.
  /// [Record members](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L723-L771)
  _Typed? _recordCall(_Typed value, _Message message, List<_Argument> args) =>
      switch ((message.access, message.name)) {
        (.getter, 'hashCode') => _recordHash(value),
        (.getter, 'runtimeType') => _runtimeType(value),
        (.getter, final name) => _recordProperty(value, name),
        (.method, 'toString') when args.isEmpty => _recordText(value),
        (.method, '==') => _boolean(_equality(value, args.single.value)),
        (.method, final name) => switch (_recordProperty(value, name)) {
          final field? => _callValue(field, args, message.types),
          null => null,
        },
        _ => null,
      };

  _Typed _recordHash(_Typed value) {
    final fields = (value.kind as _Record).fields;
    final message = _message(.getter, 'hashCode');
    final type = library.typeProvider.intType;
    var hash = _literal(fields.length);
    for (var i = 0; i < fields.length; i++) {
      final own = _send(_fieldOf(value, i), message, const [], type).word;
      hash = _define(
        IntMultiply(_define(IntXor(hash, own)), _literal(_hashFactor)),
      );
    }
    return _integer(hash);
  }

  _Record? _joinRecords(_Record a, _Record b) {
    final fields = [
      for (final (i, f) in a.fields.indexed) ?_joinKinds(f, b.fields[i]),
    ];
    return fields.length < a.fields.length
        ? null
        : _Record(
            a.positional,
            a.names,
            fields,
            nullable: a.nullable || b.nullable,
          );
  }

  bool _hasShape(_Record kind, RecordType type) =>
      kind.positional == type.positionalFields.length &&
      kind.names.length == type.namedFields.length &&
      kind.names.indexed.every((n) => type.namedFields[n.$1].name == n.$2);

  /// Whether every record of [kind] has [type].
  bool _recordFits(_Record kind, DartType type) {
    if (kind.nullable && !library.typeSystem.isNullable(type)) return false;
    if (type is! RecordType) {
      final record = library.typeProvider.recordType;
      return library.typeSystem.isSubtypeOf(record, type);
    }
    final types = _fieldTypes(type);
    return _hasShape(kind, type) &&
        kind.fields.indexed.every((f) => _assignable(types[f.$1], f.$2));
  }

  /// A record has the type if it has the shape and each field has its type.
  /// [Subtyping](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L517-L530)
  ValueId _isRecord(_Typed value, _Record kind, DartType type) {
    if (kind.nullable) {
      return _choose(
        _define(IsNull(value.lanes.first)),
        () => _flag(library.typeSystem.isNullable(type)),
        () => _boolean(_hasType(_as(value, kind.present), type)),
      ).word;
    }
    if (type case InterfaceType(
      isDartAsyncFutureOr: true,
      :final typeArguments,
    )) {
      return _hasType(value, typeArguments.single);
    }
    if (type is! RecordType || !_hasShape(kind, type)) return _literal(0);
    ValueId? all;
    for (final (i, own) in _fieldTypes(type).indexed) {
      final test = _hasType(_fieldOf(value, i), own);
      if (_answerOf(test) == false) return _literal(0);
      all = all == null ? test : _define(IntAnd(all, test));
    }
    return all ?? _literal(1);
  }

  /// Two records are equal if they have the same shape and equal fields.
  /// [Equality](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L705-L725)
  /// Whether two records have the same shape and fields that are the [same].
  ValueId _sameRecords(_Typed left, _Typed right, _Sameness same) {
    final a = left.kind as _Record, b = right.kind as _Record;
    final x = _isNull(left), y = _isNull(right);
    ValueId fields() => a.shape == b.shape
        ? _sameFields(_as(left, a.present), _as(right, b.present), same)
        : _literal(0);
    if (x == null && y == null) return fields();
    final none = x ?? _literal(0), other = y ?? _literal(0);
    return _choose(
      _define(IntOr(none, other)),
      () => _boolean(_define(IntAnd(none, other))),
      () => _boolean(fields()),
    ).word;
  }

  ValueId _sameFields(
    _Typed left,
    _Typed right,
    _Sameness same, [
    int from = 0,
  ]) {
    if (from == (left.kind as _Record).fields.length) return _literal(1);
    final first = same(_fieldOf(left, from), _fieldOf(right, from));
    if (from + 1 == (left.kind as _Record).fields.length) return first;
    return _choose(
      first,
      () => _boolean(_sameFields(left, right, same, from + 1)),
      () => _flag(false),
    ).word;
  }

  _Typed _recordText(_Typed value) {
    final kind = value.kind as _Record;
    return _joined([
      '(',
      for (final i in Iterable<int>.generate(kind.fields.length)) ...[
        '${i > 0 ? ', ' : ''}'
            '${i < kind.positional ? '' : '${kind.names[i - kind.positional]}: '}',
        _fieldOf(value, i),
      ],
      ')',
    ]);
  }

  /// A record as an object with a general word for each field.
  _Typed _box(_Typed value) {
    final record = _as(value, (value.kind as _Record).general);
    final fields = (record.kind as _Record).fields;
    final object = _define(
      NewInstance(
        sources._recordTag(record.kind as _Record),
        fields.length,
        storage: .unlessEscaping,
      ),
    );
    for (final (i, _) in fields.indexed) {
      final word = _fieldOf(record, i).word;
      _define(WriteField(object, i, word, reference: true));
    }
    return .of(_Value.managed, object);
  }

  /// The record in the object that [value] is known to be.
  _Typed _unbox(ValueId value, _Record kind) => _record(
    kind,
    (i) => _as(
      .of(
        _Value.managed,
        _define(ReadField(value, i, reference: true, size: kind.fields.length)),
      ),
      kind.fields[i],
    ),
  );

  ValueId _hasTag(ValueId value, int tag) =>
      _define(WordEquals(_define(ValueTag(value, _tags)), _tagNumber(tag)));

  ValueId _isBoxed(ValueId value, RecordType type) {
    final kind = _Record(
      type.positionalFields.length,
      [for (final f in type.namedFields) f.name],
      [for (final _ in _fieldTypes(type)) _Value.managed],
    );
    ValueId present() => _choose(
      _hasTag(value, sources._recordTag(kind)),
      () => _boolean(_hasType(_unbox(value, kind), type)),
      () => _flag(false),
    ).word;
    return library.typeSystem.isNullable(type)
        ? _choose(
            _define(IsNull(value)),
            () => _flag(true),
            () => _boolean(present()),
          ).word
        : present();
  }
}

extension on LibraryMir {
  int _recordTag(_Record kind) => _records.putIfAbsent(kind.shape, () {
    final edges = [for (final (i, _) in kind.fields.indexed) i];
    return (kind: kind.general, tag: _traced((strong: edges, weak: null)));
  }).tag;
}
