part of 'core.dart';

abstract class Invocation {
  external Invocation();
  external factory Invocation.method(
    Symbol memberName,
    Iterable<Object?>? positionalArguments, [
    Map<Symbol, Object?>? namedArguments,
  ]);
  external factory Invocation.genericMethod(
    Symbol memberName,
    Iterable<Type>? typeArguments,
    Iterable<Object?>? positionalArguments, [
    Map<Symbol, Object?>? namedArguments,
  ]);
  external factory Invocation.getter(Symbol name);
  external factory Invocation.setter(Symbol memberName, Object? argument);
  Symbol get memberName;
  external List<Type> get typeArguments;
  List<dynamic> get positionalArguments;
  Map<Symbol, dynamic> get namedArguments;
  bool get isMethod;
  bool get isGetter;
  bool get isSetter;
  external bool get isAccessor;
}
