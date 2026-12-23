part of 'core.dart';

abstract interface class Type {
  int get hashCode;
  bool operator ==(Object other);
  String toString();
}

/// A type at run time. The compiler makes one object for each type but those
/// of records, so equal types are identical.
final class _RuntimeType implements Type {
  final int _hash;
  final String _text;

  const _RuntimeType(this._hash, this._text);

  int get hashCode => _hash;
  String toString() => _text;
}

/// The type of a record, which has the types of its [_fields]. The last ones
/// have [_names], each after a space.
final class _RecordType implements Type {
  final List<Type> _fields;
  final String _names;

  const _RecordType(this._fields, this._names);

  int get hashCode => Object.hash(_names, Object.hashAll(_fields));

  bool operator ==(Object other) {
    if (other is! _RecordType ||
        other._names != _names ||
        other._fields.length != _fields.length) {
      return false;
    }
    for (var i = 0; i < _fields.length; i++) {
      if (_fields[i] != other._fields[i]) return false;
    }
    return true;
  }

  String toString() {
    final names = _names.split(' '), count = _fields.length;
    final positional = count - names.length + 1;
    final fields = [
      for (var i = 0; i < positional; i++) '${_fields[i]}',
      if (positional < count)
        '{${[for (var i = positional; i < count; i++) '${_fields[i]} ${names[i - positional + 1]}'].join(', ')}}',
    ];
    return count == 1 && positional == 1
        ? '(${fields.single},)'
        : '(${fields.join(', ')})';
  }
}
