part of '../dartc_frontend.dart';

/// Whether two values are equal, or identical.
typedef _Sameness = ValueId Function(_Typed left, _Typed right);

/// Records, held as the lanes of their fields.
extension on _Builder {
  _Typed _recordLiteral(Node node) {
    final type = source.type(node) as RecordType;
    final kind = _declared(type);
    if (kind is! _Record) throw const _OutsideSlice();
    final values = List<_Typed?>.filled(kind.fields.length, null);
    var positional = 0;
    for (final field in source.all(source.tree.leftPlace(node))) {
      final (name, value) = source.named(field);
      final at = name == null
          ? positional++
          : kind.positional + kind.names.indexOf(name);
      values[at] = _evaluated(value, type.fields[at]);
    }
    return _record(kind, (i) => _as(values[i]!, kind.fields[i]));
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
    final field = kind.fields[index];
    var at = kind._flagged ? 1 : 0;
    if (record.lanes.length == kind.fields.length + at) {
      return .of(field, record.lanes[at + index]);
    }
    for (var i = 0; i < index; i++) {
      at += kind.fields[i].lanes.length;
    }
    return _Typed(field, record.lanes.sublist(at, at + field.lanes.length));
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
  /// [Record members](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/records/feature-specification.md#L723-L771)
  _Typed? _recordCall(_Typed value, _Message message, List<_Argument> args) =>
      switch ((message.access, message.name)) {
        (.getter, 'hashCode') => _recordHash(value),
        (.getter, 'runtimeType') => _runtimeType(value),
        (.getter, final name) => _recordProperty(value, name),
        (.method, 'toString') when args.isEmpty => _recordText(value),
        (.method, '==') => _boolean(_equality(value, args.single.value)),
        (.method, 'noSuchMethod') when args.length == 1 => _refused(
          value,
          args,
        ),
        (.method, final name) => switch (_recordProperty(value, name)) {
          final field? => _callValue(field, args, message.types),
          null => null,
        },
        _ => null,
      };

  _Typed _recordHash(_Typed value) {
    final fields = (value.kind as _Record).fields;
    final message = _message(.getter, 'hashCode');
    final type = model.intType;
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

  bool hasShape(_Record kind, RecordType type) =>
      kind.positional == type.positionalFields.length &&
      kind.names.length == type.namedFields.length &&
      kind.names.indexed.every((n) => type.namedFields[n.$1].name == n.$2);

  /// Whether every record of [kind] has [type].
  bool _recordFits(_Record kind, DartType type) {
    if (kind.nullable && !model.isNullable(type)) return false;
    if (type is! RecordType) {
      final record = model.recordClass;
      return model.isSubtypeOf(record, type);
    }
    final types = type.fields;
    return hasShape(kind, type) &&
        kind.fields.indexed.every((f) => _assignable(types[f.$1], f.$2));
  }

  /// A record has the type if it has the shape and each field has its type.
  /// [Subtyping](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/records/feature-specification.md#L517-L530)
  ValueId _isRecord(_Typed value, _Record kind, DartType type) {
    if (kind.nullable) {
      return _choose(
        _define(IsNull(value.lanes.first)),
        () => _flag(model.isNullable(type)),
        () => _boolean(_hasType(_as(value, kind.present), type)),
      ).word;
    }
    if (type case InterfaceType(
      isDartAsyncFutureOr: true,
      :final typeArguments,
    )) {
      return _hasType(value, typeArguments.single);
    }
    if (type is! RecordType || !hasShape(kind, type)) return _literal(0);
    ValueId? all;
    for (final (i, own) in type.fields.indexed) {
      final test = _hasType(_fieldOf(value, i), own);
      if (_answerOf(test) == false) return _literal(0);
      all = all == null ? test : _define(IntAnd(all, test));
    }
    return all ?? _literal(1);
  }

  /// Two records are equal if they have the same shape and equal fields.
  /// [Equality](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/records/feature-specification.md#L705-L725)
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

  String _fieldPrefix(_Record kind, int i) =>
      '${i > 0 ? ', ' : '('}'
      '${i < kind.positional ? '' : '${kind.names[i - kind.positional]}: '}';

  _Typed _recordText(_Typed value, [_Typed Function(int)? prefix]) =>
      _joined(_recordParts(value, prefix: prefix));

  /// The parts of a record, before joining them or writing them to a buffer.
  List<Object> _recordParts(
    _Typed value, {
    _Typed Function(int)? prefix,
    bool forBuffer = false,
  }) {
    final kind = value.kind as _Record;
    if (kind.fields.isEmpty) return ['()'];
    // A buffer must finish all calls to user code before the first write.
    _Typed field(int i) {
      final part = _fieldOf(value, i);
      return forBuffer ? _shownValue(part) : part;
    }

    return [
      for (final i in Iterable<int>.generate(kind.fields.length)) ...[
        prefix?.call(i) ?? _fieldPrefix(kind, i),
        field(i),
      ],
      ')',
    ];
  }
}
