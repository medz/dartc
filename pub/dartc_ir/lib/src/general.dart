part of '../mir.dart';

/// Scalars as general values. A box never changes.
sealed class GeneralOp() extends MirOp {
  @override
  GeneralOp withInputs(ValueId Function(ValueId) use) => switch (this) {
    ToGeneral o => ToGeneral(use(o.value), o.from, boxTag: o.boxTag),
    FromGeneral o => FromGeneral(use(o.value), o.to),
    ValueTag o => ValueTag(use(o.value), o.tags, present: o.present),
  };

  @override
  Object get form => switch (this) {
    ToGeneral(:final from, :final boxTag) => (ToGeneral, from, boxTag),
    FromGeneral(:final to) => (FromGeneral, to),
    ValueTag(:final tags, :final present) => (ValueTag, tags, present),
  };

  @override
  Effects get effects => switch (this) {
    ToGeneral(:final boxTag?) => .allocation([
      (tag: boxTag, fields: 1, stride: null),
    ]),
    ToGeneral() || FromGeneral() || ValueTag() => .none,
  };
}

/// A scalar as a general value. A large int or a double is boxed.
final class ToGeneral(
  final ValueId value,
  final Scalar from, {
  final int? boxTag,
}) extends GeneralOp {
  this : assert((boxTag == null) == (from == .boolean));
}

/// The scalar in a general value already known to hold one.
final class FromGeneral(final ValueId value, final Scalar to) extends GeneralOp;

/// The class tag of any general value, including null, ints and bools. A
/// [present] value is not null.
final class ValueTag(
  final ValueId value,
  final GeneralTags tags, {
  final bool present = false,
}) extends GeneralOp;
