import 'canonical.dart';
import 'closures.dart';
import 'ids.dart';
import 'subtypes.dart';
import 'types.dart';
import 'upper_bounds.dart';

/// All that can be asked about types.
final class Algebra(final Types types, final Hierarchy classes) {
  late final objectOrNull = types.unbounded = types.nullable(
    types.interface(classes.object),
  );
  late final subtypes = Subtypes(types, classes);
  late final canonical = Canonical(types, classes, subtypes);
  late final closures = Closures(
    types,
    objectOrNull: objectOrNull,
    function: types.interface(classes.function),
  );

  /// The [bound] that a program has for a type parameter, which differs from
  /// that of one without a bound.
  TypeId written(TypeId bound) =>
      bound == objectOrNull ? types.twiceNullable(bound) : bound;

  late final bounds = UpperBounds(types, classes, subtypes, closures);
}
