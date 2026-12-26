part of '../mir.dart';

/// Even a scalar native call can observe the caller's thread. Foreign
/// memory may alias. Keep each access ordered with respect to calls.
sealed class ForeignOp() extends MirOp {
  @override
  ForeignOp _reading(ValueId Function(ValueId) use) => switch (this) {
    ForeignSlot() => this,
    ForeignRead o => ForeignRead(use(o.base), o.offset, o.storage),
    ForeignCall o => ForeignCall(
      use(o.address),
      o.prototype,
      o.arguments.map(use),
      record: o.record == null ? null : use(o.record!),
    ),
  };

  @override
  Effects get effects => switch (this) {
    ForeignSlot() => .none,
    ForeignRead() => const Effects(reads: [.native]),
    // C reaches the collector only through a callback, for which the driver
    // gives the call a record.
    ForeignCall(:final prototype, :final record) => Effects.call(
      collects: record != null,
      result: prototype.result.storage.format == .aggregate ? .frame : .value,
    ),
  };
}

/// A private zero word until first resolution. A successful address and
/// its library then remain valid for the lifetime of the command.
final class ForeignSlot(final String symbol) extends ForeignOp;

final class ForeignRead(
  final ValueId base,
  final int offset,
  final ForeignStorage storage,
) extends ForeignOp;

/// Calls the function of C at [address]. One that can call back goes through
/// [enterC], which notes the frame in the cells [record].
final class ForeignCall(
  final ValueId address,
  final ForeignPrototype prototype,
  Iterable<ValueId> operands, {
  final ValueId? record,
}) extends ForeignOp {
  final List<ValueId> arguments = .unmodifiableOf(operands);
}
