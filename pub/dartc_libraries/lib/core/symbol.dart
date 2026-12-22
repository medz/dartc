part of 'core.dart';

abstract class Symbol {
  static const Symbol unaryMinus = Symbol("unary-");
  static const Symbol empty = Symbol("");
  const factory Symbol(String name) = _Symbol;
  int get hashCode;
  bool operator ==(Object other);
}

final class _Symbol implements Symbol {
  final String _name;

  const _Symbol(this._name);

  /// Programs may have symbols of their own class.
  static String nameOf(Symbol symbol) =>
      symbol is _Symbol ? symbol._name : symbol.toString();

  int get hashCode => _name.hashCode;
  bool operator ==(Object other) => other is _Symbol && other._name == _name;

  String toString() => 'Symbol("$_name")';
}
