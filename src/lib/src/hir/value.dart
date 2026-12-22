/// The Dart types a value can have.
enum HirType(final String dartName) {
  integer('int'),
  float('double'),
  boolean('bool'),

  /// An object or null.
  reference('reference'),
}

/// Something usable as an operand, defined exactly once.
abstract class HirValue() {
  /// The value's type; null for an operation without a result.
  HirType? get type;
}

/// A value received by a block from each edge that enters it.
final class HirParameter(@override final HirType type) extends HirValue;
