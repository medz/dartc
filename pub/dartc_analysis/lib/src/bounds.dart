import 'headers.dart';
import 'ids.dart';
import 'program.dart';
import 'rewriting.dart';
import 'types.dart';
import 'variance.dart';

/// Tells whether types keep to the bounds of the type parameters that they
/// have arguments for.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L7685-L7790)
final class Bounds(final Program _program) {
  Types get _types => _program.types;
  Headers get _headers => _program.headers;

  /// Whether the [arguments] of [id] are subtypes of its bounds.
  bool isRegular(DeclarationId id, List<TypeId> arguments) {
    final (first, count) = _headers.variablesOf(id);
    final subtypes = _program.algebra.subtypes;
    for (var i = 0; i < count; i++) {
      final bound = _types.boundOf(VariableId(first.index + i));
      if (!subtypes.isSubtype(
        arguments[i],
        _types.substitute(bound, first, arguments),
      )) {
        return false;
      }
    }
    return true;
  }

  /// Whether the [arguments] of [id] keep to its bounds, or would if `Never`
  /// was in the place of what is above all types.
  bool isWell(DeclarationId id, List<TypeId> arguments) {
    if (arguments.isEmpty || isRegular(id, arguments)) return true;
    final (first, count) = _headers.variablesOf(id);
    final isAlias = _program.declarations.kind(id) == .alias;
    final own = isAlias ? _headers.thisType(id) : TypeId.none;
    final turned = [
      for (var i = 0; i < count; i++)
        _turned(
          arguments[i],
          isAlias &&
                  _types.varianceOf(VariableId(first.index + i), own) ==
                      .contravariant
              ? .contravariant
              : .covariant,
        ),
    ];
    if (!isRegular(id, turned)) return false;
    return !isAlias || isWellInside(_headers.typeOf(id, arguments));
  }

  /// Whether all types in [type] are well-bounded.
  bool isWellInside(TypeId type) {
    final isClass = _types.kind(type) == .interface;
    if (isClass && !isWell(_types.classOf(type), _types.arguments(type))) {
      return false;
    }
    var isWhole = true;
    _types.mapParts(type, (part) {
      isWhole = isWhole && isWellInside(part);
      return part;
    });
    return isWhole;
  }

  /// [type] with the types that are above all where it is covariant, and those
  /// below all where it is contravariant, replaced by the opposite.
  TypeId _turned(TypeId type, Variance variance) {
    final subtypes = _program.algebra.subtypes;
    final isUp = variance == .covariant || variance == .none;
    if (isUp && subtypes.isTop(type)) return TypeId.never;
    if (variance == .contravariant && _types.kind(type) == .never) {
      return _headers.objectOrNull;
    }
    TypeId turn(TypeId part, Variance own) =>
        _turned(part, (isUp ? Variance.covariant : variance).around(own));
    return _types.mapParts(
      type,
      (part) => turn(part, .covariant),
      mapParameter: (part) => turn(part, .contravariant),
      mapBound: (part) => turn(part, .invariant),
    );
  }
}
