import 'headers.dart';
import 'ids.dart';
import 'program.dart';
import 'rewriting.dart';
import 'types.dart';
import 'variance.dart';

/// Tells whether types keep to the bounds of the type parameters that they
/// have arguments for.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L7687-L7792)
final class Bounds(final Program _program) {
  Types get _types => _program.types;
  Headers get _headers => _program.headers;

  /// Whether the [arguments] of [id] are subtypes of its bounds.
  bool isRegular(DeclarationId id, List<TypeId> arguments) {
    final (first, count) = _headers.variablesOf(id);
    arguments = arguments.map(_headers.expand).toList();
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
  /// was in the place of what is above all types. What an alias among them
  /// stands for would hide where that is.
  bool isWell(DeclarationId id, List<TypeId> arguments) {
    if (arguments.isEmpty || isRegular(id, arguments)) return true;
    final variances = _headers.variancesOf(id);
    final turned = [
      for (var i = 0; i < arguments.length; i++)
        _turned(arguments[i], variances[i]),
    ];
    if (!isRegular(id, turned)) return false;
    return _program.declarations.kind(id) != .alias ||
        isWellInside(_headers.writtenBodyOf(id, arguments));
  }

  /// Whether all types in [type] are well-bounded.
  bool isWellInside(TypeId type) {
    var isWhole = switch (_types.kind(type)) {
      .interface => isWell(_types.classOf(type), _types.arguments(type)),
      .alias => isWell(_types.aliasOf(type), _types.aliasArguments(type)),
      _ => true,
    };
    _types.mapParts(type, (part) {
      isWhole = isWhole && isWellInside(part);
      return part;
    });
    return isWhole;
  }

  /// [type] with the types that are below all where it is contravariant, and
  /// those above all where it is not, replaced by the opposite.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L875-L884)
  TypeId _turned(TypeId type, Variance variance) {
    final expanded = _headers.expand(type);
    if (variance != .contravariant) {
      if (_program.algebra.subtypes.isTop(expanded)) return TypeId.never;
    } else if (_program.algebra.subtypes.isBottom(expanded)) {
      return _headers.objectOrNull;
    }
    TypeId turn(TypeId part, Variance own) =>
        _turned(part, variance.around(own));
    return _types.mapParts(
      type,
      (part) => turn(part, .covariant),
      mapParameter: (part) => turn(part, .contravariant),
      mapBound: (part) => turn(part, .invariant),
    );
  }
}
