part of 'core.dart';

abstract final class Record {
  Type get runtimeType;
  int get hashCode;
  bool operator ==(Object other);
  String toString();
}

_TypeForm _formOf(Object record) => known(recordForm(record));

/// The field of [record] at [i], where the last bits of [kinds] tell its kind.
Object? _fieldAt(Object record, int i, int kinds) {
  final at = wordOf(record) + 8 * (i + 1);
  return switch (kinds & 3) {
    1 => valueOf(loadInt64(at)),
    2 => loadInt64(at),
    _ => loadFloat64(at),
  };
}

/// Whether two records are identical, which only their fields tell.
/// [Identity](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L773-L790)
bool _areSameRecords(Object a, Object b) =>
    _compareRecords(a, b, (x, y) => identical(x, y));

bool _areEqualRecords(Object a, Object b) =>
    _compareRecords(a, b, (x, y) => x == y);

/// A pair of boxes can store the same field in different ways.
bool _compareRecords(Object a, Object b, bool Function(Object?, Object?) same) {
  if (!identical(_formOf(a), _formOf(b))) return false;
  var kinds = recordKinds(a), others = recordKinds(b);
  for (var i = 0; kinds != 0; i++) {
    if (!same(_fieldAt(a, i, kinds), _fieldAt(b, i, others))) return false;
    kinds >>>= 2;
    others >>>= 2;
  }
  return true;
}

String _recordText(Object record) {
  final shape = _formOf(record)._shape, first = shape._positional;
  var text = '(';
  var kinds = recordKinds(record);
  for (var i = 0; kinds != 0; i++) {
    final comma = i > 0 ? ', ' : '';
    final name = i < first ? '' : '${shape._names[i - first]}: ';
    text = '$text$comma$name${_fieldAt(record, i, kinds)}';
    kinds >>>= 2;
  }
  return '$text)';
}

/// The type of [record], which has those of its fields.
_RuntimeType _recordType(Object record, bool isShown) {
  final form = _formOf(record), shape = form._shape;
  final count = shape._positional + shape._names.length;
  final types = Storage<_RuntimeType>(count);
  var kinds = recordKinds(record);
  for (var i = 0; i < count; i++) {
    types[i] = known(typeOf(_fieldAt(record, i, kinds), isShown));
    kinds >>>= 2;
  }
  return _madeType(form, types, false);
}

/// Whether the fields of [record] have the arguments of [type], which is one
/// of records with the same shape.
bool _fieldsHave(Object record, _RuntimeType type) {
  var kinds = recordKinds(record);
  for (var i = 0; kinds != 0; i++) {
    final wanted = type._arguments[i];
    if (!isOfType(_fieldAt(record, i, kinds), wanted)) return false;
    kinds >>>= 2;
  }
  return true;
}

/// After testing the value argument of FutureOr and the fields of matching
/// shapes, only these supertypes of Record can still match.
/// [Subtyping](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/subtyping.md#L130-L256)
bool _otherRecordType(_RuntimeType type) {
  final sort = type._form._sort;
  return sort == .top || sort == .object || sort == .record;
}
