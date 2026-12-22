part of '../dartc_frontend.dart';

/// Records, held as the lanes of their fields.
extension on _Builder {
  _Typed _recordLiteral(RecordLiteral literal) {
    final kind = sources._declared(literal.staticType);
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
    final values = [
      ...positional,
      for (final field in kind.type.namedFields) named[field.name]!,
    ];
    return _Typed(kind, [
      for (final (i, value) in values.indexed)
        ..._as(value, kind.fields[i]).lanes,
    ]);
  }

  _Typed? _recordProperty(_Typed record, String name) {
    final index = _fieldIndex((record.kind as _Record).type, name);
    return index == null ? null : _fieldOf(record, index);
  }

  int? _fieldIndex(RecordType type, String name) {
    for (final (i, _) in type.positionalFields.indexed) {
      if (name == '\$${i + 1}') return i;
    }
    for (final (i, field) in type.namedFields.indexed) {
      if (field.name == name) return type.positionalFields.length + i;
    }
    return null;
  }

  /// The words behind the tag: the fields of a record, or a list's length.
  _Typed? _shapeProperty(_Typed value, String name) {
    final choices = (value.kind as _Shapes).choices;
    if (choices.every((c) => c.type.isDartCoreList)) {
      return name == 'length'
          ? _integer(_define(ReadCell(value.word, 1)))
          : null;
    }
    final kind = sources._declared(choices.singleOrNull?.type);
    if (kind is! _Record) return null;
    final index = _fieldIndex(kind.type, name);
    if (index == null) return null;
    return .of(kind.fields[index], _define(ReadCell(value.word, index + 1)));
  }

  _Shapes _shape(DartType type, {bool freshList = false}) {
    type = type.extensionTypeErasure;
    final tags = sources._typeTags;
    return _Shapes([
      (
        type: type,
        tag: tags.putIfAbsent((type, freshList), () => tags.length),
        freshList: freshList,
      ),
    ]);
  }

  /// Only a record whose fields' types are exact has its static type.
  _Shapes? _shapes(_Kind kind) => switch (kind) {
    _Shapes() => kind,
    _Value.nullValue => _shape(element.library.typeProvider.nullType),
    _Record(:final fields)
        when fields.every(
          (f) => f is _Value && f.lanes.length == 1 && _coreType(f) != null,
        ) =>
      _shape(kind.type),
    _ => null,
  };

  _Typed _asShape(_Typed value, _Shapes to) {
    final from = _shapes(value.kind) ?? (throw const _OutsideSlice());
    if (!from.choices.every(to.choices.contains)) throw const _OutsideSlice();
    return value.kind is _Shapes
        ? value.as(to)
        : _bundle(to, from.choices.single.tag, value.lanes);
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
      if (element.library.typeSystem.isSubtypeOf(
        c.type,
        target.extensionTypeErasure,
      ))
        c,
  ]);
}
