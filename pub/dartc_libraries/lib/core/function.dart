part of 'core.dart';

abstract final class Function {
  // The compiler builds each call by the arguments it is given, this one too.
  static apply(
    Function function,
    List<dynamic>? positionalArguments, [
    Map<Symbol, dynamic>? namedArguments,
  ]) => apply(function, positionalArguments, namedArguments);
  int get hashCode;
  bool operator ==(Object other);
}
