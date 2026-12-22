part of '../dartc_frontend.dart';

/// Records, held as the lanes of their fields.
extension on _Builder {
  _Typed _recordLiteral(RecordLiteral literal) {
    if (literal.isConst)
      return _constant(literal.computeConstantValue()?.value);
    final kind = _declared(literal.staticType);
    if (kind is! _Record) throw const _OutsideSlice();
    final positional = <_Typed>[], named = <String, _Typed>{};
    for (final field in literal.fields) {
      final value = _expression(field.fieldExpression);
      if (field is RecordLiteralNamedField) {
        named[field.name.lexeme] = value;
      } else {
        positional.add(value);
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
    if (from.shape != to.shape) throw const _OutsideSlice();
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
    if (type is! RecordType || !_hasShape(kind, type)) return _literal(0);
    return _fieldTypes(type).indexed
        .map((f) => _hasType(_fieldOf(value, f.$1), f.$2))
        .reduce((a, b) => _define(IntAnd(a, b)));
  }

  /// Two records are equal if they have the same shape and equal fields.
  /// [Equality](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L705-L725)
  ValueId _equalRecords(_Typed left, _Typed right) {
    final a = left.kind as _Record, b = right.kind as _Record;
    final x = _isNull(left), y = _isNull(right);
    ValueId fields() => a.shape == b.shape
        ? _equalFields(_as(left, a.present), _as(right, b.present))
        : _literal(0);
    if (x == null && y == null) return fields();
    final none = x ?? _literal(0), other = y ?? _literal(0);
    return _choose(
      _define(IntOr(none, other)),
      () => _boolean(_define(IntAnd(none, other))),
      () => _boolean(fields()),
    ).word;
  }

  ValueId _equalFields(_Typed left, _Typed right, [int from = 0]) {
    if (from == (left.kind as _Record).fields.length) return _literal(1);
    final first = _equality(_fieldOf(left, from), _fieldOf(right, from));
    if (from + 1 == (left.kind as _Record).fields.length) return first;
    return _choose(
      first,
      () => _boolean(_equalFields(left, right, from + 1)),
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
        storage: .heap,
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
      _define(WordEquals(_define(ValueTag(value, _tags)), _literal(tag)));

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

  /// The length behind the tag of a list.
  _Typed? _shapeProperty(_Typed value, String name) =>
      name == 'length' ? _integer(_define(ReadCell(value.word, 1))) : null;

  _Shapes _shape(DartType type, {bool freshList = false}) {
    final tags = sources._typeTags;
    return _Shapes([
      (
        type: type,
        tag: tags.putIfAbsent((type, freshList), () => tags.length),
        freshList: freshList,
      ),
    ]);
  }

  _Shapes? _shapes(_Kind kind) => switch (kind) {
    _Shapes() => kind,
    _Value.nullValue => _shape(library.typeProvider.nullType),
    _ => null,
  };

  _Typed _asShape(_Typed value, _Shapes to) {
    final from = _shapes(value.kind) ?? (throw const _OutsideSlice());
    if (!from.choices.every(to.choices.contains)) throw const _OutsideSlice();
    return value.kind is _Shapes
        ? value.as(to)
        : _bundle(to, from.choices.single.tag, const []);
  }

  _Typed _bundle(_Shapes kind, int tag, List<ValueId> fields) {
    final area = _define(NewCells(1 + fields.length));
    _define(WriteCell(area, 0, _literal(tag)));
    for (final (i, field) in fields.indexed) {
      _define(WriteCell(area, i + 1, field));
    }
    return .of(kind, area);
  }

  /// What a promotion leaves of the possible shapes.
  _Shapes _narrow(_Shapes shapes, DartType target) => _Shapes([
    for (final c in shapes.choices)
      if (library.typeSystem.isSubtypeOf(c.type, scope.resolve(target))) c,
  ]);
}

extension on LibraryMir {
  int _recordTag(_Record kind) => _records.putIfAbsent(kind.shape, () {
    final edges = [for (final (i, _) in kind.fields.indexed) i];
    return (kind: kind.general, tag: _traced((strong: edges, weak: null)));
  }).tag;
}
