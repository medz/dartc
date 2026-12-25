import 'ids.dart';
import 'rewriting.dart';
import 'types.dart';

/// How a type changes with one of its parts.
enum Variance() {
  /// Not at all, as the part is not there.
  none,

  /// It is a subtype where the part is one.
  covariant,

  /// It is a supertype where the part is a subtype.
  contravariant,

  /// It is another type.
  invariant;

  Variance or(Variance other) => this == none || this == other
      ? other
      : other == none
      ? this
      : invariant;

  /// That of a part in a part with [inner] of what is a part with this one.
  Variance around(Variance inner) => switch ((this, inner)) {
    (none, _) || (_, none) => none,
    (invariant, _) || (_, invariant) => invariant,
    _ => this == inner ? covariant : contravariant,
  };
}

extension VarianceIn on Types {
  /// How [type] changes with the type parameter [variable].
  /// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L22970-L23060)
  Variance varianceOf(VariableId variable, TypeId type) {
    if (!isOpen(type)) return .none;
    if (kind(type) == .variable) {
      return variableOf(type) == variable ? .covariant : .none;
    }
    var found = Variance.none;
    TypeId see(TypeId part, Variance around) {
      found = found.or(around.around(varianceOf(variable, part)));
      return part;
    }

    mapParts(
      type,
      (part) => see(part, .covariant),
      mapParameter: (part) => see(part, .contravariant),
      mapBound: (part) => see(part, .invariant),
    );
    return found;
  }
}
