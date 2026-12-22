/// Types of a program with others in place of type parameters.
library;

// The analyzer only substitutes the types of members publicly.
// ignore_for_file: implementation_imports
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/src/dart/element/type_algebra.dart' show Substitution;

/// [type] with each of [parameters] replaced by the one of [arguments] at the
/// same place.
DartType substitute(
  DartType type,
  List<TypeParameterElement> parameters,
  List<DartType> arguments,
) => Substitution.fromPairs2(parameters, arguments).substituteType(type);
