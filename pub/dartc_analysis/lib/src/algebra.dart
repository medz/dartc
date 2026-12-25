import 'canonical.dart';
import 'closures.dart';
import 'subtypes.dart';
import 'types.dart';
import 'upper_bounds.dart';

/// All that can be asked about types.
final class Algebra(final Types types, final Hierarchy classes) {
  late final subtypes = Subtypes(types, classes);
  late final canonical = Canonical(types, classes, subtypes);
  late final closures = Closures(
    types,
    objectOrNull: types.nullable(types.interface(classes.object)),
    function: types.interface(classes.function),
  );
  late final bounds = UpperBounds(types, classes, subtypes, closures);
}
