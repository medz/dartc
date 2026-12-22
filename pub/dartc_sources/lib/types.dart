/// Types of a program with others in place of type parameters.
library;

// The analyzer only substitutes the types of members publicly.
// ignore_for_file: implementation_imports
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/dart/element/type_system.dart';
import 'package:analyzer/src/dart/element/type.dart' show TypeImpl;
import 'package:analyzer/src/dart/element/type_algebra.dart' show Substitution;
import 'package:analyzer/src/dart/element/type_system.dart' show TypeSystemImpl;
import 'package:analyzer/src/dart/resolver/applicable_extensions.dart'
    show ExtensionsExtensions;

/// [type] with each of [parameters] replaced by the one of [arguments] at the
/// same place.
DartType substitute(
  DartType type,
  List<TypeParameterElement> parameters,
  List<DartType> arguments,
) => Substitution.fromPairs2(parameters, arguments).substituteType(type);

/// The type that stands for all types that mean the same as [type].
/// [Normalization](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/normalization.md)
DartType normalize(DartType type, TypeSystem system) =>
    (system as TypeSystemImpl).normalize(type as TypeImpl);

/// What the type parameters of the extension or extension type around [member]
/// stand for where code of [library] applies it to a value of [receiver].
List<DartType> extensionTypes(
  ExecutableElement member,
  DartType receiver,
  LibraryElement library,
) {
  final owner = member.baseElement.enclosingElement as InstanceElement;
  if (owner.typeParameters.isEmpty) return const [];
  if (owner is ExtensionElement) {
    final applied = [owner]
        .applicableTo(targetLibrary: library, targetType: receiver)
        .single;
    return [for (final p in owner.typeParameters) applied.substitution.map[p]!];
  }
  return (receiver as InterfaceType)
      .asInstanceOf(owner as ExtensionTypeElement)!
      .typeArguments;
}
