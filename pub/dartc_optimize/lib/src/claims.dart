part of '../dartc_optimize.dart';

/// A value lies at or below a base plus an offset, or at or above it. Without a
/// base it is a number.
final class _Bound(final ValueId? base, final int offset);

/// Whether a value is at most (or at least) another value plus a distance.
/// Without another value the distance is the bound.
final class const _Claim(
  final ValueId value,
  final ValueId? base, {
  required final bool above,
  required final _Point at,
}) {
  /// The same of other values or at another point.
  _Claim of(ValueId value, ValueId? base, [_Point? at]) =>
      _Claim(value, base, above: above, at: at ?? this.at);

  @override
  bool operator ==(Object other) =>
      other is _Claim &&
      value == other.value &&
      base == other.base &&
      above == other.above &&
      at == other.at;

  @override
  int get hashCode => Object.hash(value, base, above, at);
}

/// A claim under proof: the joins crossed before it, and how many others were
/// under proof then.
final class _Proof(final int distance, final int joins, final int depth);

/// What a claim held with. If that rests on one under proof, so many joins were
/// crossed.
final class _Held(final int distance, final int? joins);
