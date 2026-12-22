part of 'core.dart';

abstract interface class Type {
  int get hashCode;
  bool operator ==(Object other);
  String toString();
}

/// A type at run time. The compiler makes one object for each type, so equal
/// types are identical.
final class _RuntimeType implements Type {
  final int _hash;
  final String _text;

  const _RuntimeType(this._hash, this._text);

  int get hashCode => _hash;
  String toString() => _text;
}
