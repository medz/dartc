part of 'core.dart';

abstract class Invocation {
  Invocation();
  factory Invocation.method(
    Symbol memberName,
    Iterable<Object?>? positionalArguments, [
    Map<Symbol, Object?>? namedArguments,
  ]) => Invocation.genericMethod(
    memberName,
    null,
    positionalArguments,
    namedArguments,
  );
  factory Invocation.genericMethod(
    Symbol memberName,
    Iterable<Type>? typeArguments,
    Iterable<Object?>? positionalArguments, [
    Map<Symbol, Object?>? namedArguments,
  ]) => _Invocation(
    _Access.method,
    memberName,
    List.unmodifiable(typeArguments ?? const []),
    List.unmodifiable(positionalArguments ?? const []),
    Map.unmodifiable(namedArguments ?? const {}),
  );
  factory Invocation.getter(Symbol name) =>
      _Invocation(_Access.getter, name, const [], const [], const {});
  factory Invocation.setter(Symbol memberName, Object? argument) => _Invocation(
    _Access.setter,
    memberName,
    const [],
    List.unmodifiable([argument]),
    const {},
  );

  Symbol get memberName;
  List<Type> get typeArguments => const [];
  List<dynamic> get positionalArguments;
  Map<Symbol, dynamic> get namedArguments;
  bool get isMethod;
  bool get isGetter;
  bool get isSetter;
  bool get isAccessor => isGetter || isSetter;
}

enum _Access { method, getter, setter }

final class _Invocation extends Invocation {
  final _Access _access;
  final Symbol memberName;
  final List<Type> typeArguments;
  final List<dynamic> positionalArguments;
  final Map<Symbol, dynamic> namedArguments;

  _Invocation(
    this._access,
    this.memberName,
    this.typeArguments,
    this.positionalArguments,
    this.namedArguments,
  );

  bool get isMethod => _access == _Access.method;
  bool get isGetter => _access == _Access.getter;
  bool get isSetter => _access == _Access.setter;
}

/// A call that found no member. The compiler makes it with the [_names] of the
/// last [_arguments].
final class _MissedCall extends Invocation {
  final int _access;
  final Symbol memberName;
  final List<Type> typeArguments;
  final List<dynamic> _arguments;
  final List<Symbol> _names;

  _MissedCall(
    this._access,
    this.memberName,
    this.typeArguments,
    this._arguments,
    this._names,
  );

  int get _positional => _arguments.length - _names.length;

  List<dynamic> get positionalArguments => _names.isEmpty
      ? _arguments
      : List.unmodifiable(_arguments.getRange(0, _positional));

  Map<Symbol, dynamic> get namedArguments {
    final first = _positional;
    return Map.unmodifiable({
      for (var i = 0; i < _names.length; i++) _names[i]: _arguments[first + i],
    });
  }

  bool get isMethod => _access == 0;
  bool get isGetter => _access == 1;
  bool get isSetter => _access == 2;
}
