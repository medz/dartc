part of 'core.dart';

abstract final class Function {
  external static apply(
    Function function,
    List<dynamic>? positionalArguments, [
    Map<Symbol, dynamic>? namedArguments,
  ]);
  int get hashCode;
  bool operator ==(Object other);
}
