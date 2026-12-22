part of '../mir.dart';

/// Even a scalar native call can observe the caller's thread. Foreign
/// memory may alias. Keep each access ordered with respect to calls.
sealed class ForeignOp() extends MirOp {
  @override
  ForeignOp withInputs(ValueId Function(ValueId) use) => switch (this) {
    ForeignName() || ForeignSlot() => this,
    ForeignRead o => ForeignRead(use(o.base), o.offset, o.storage),
    ForeignWrite o => ForeignWrite(
      use(o.base),
      o.offset,
      o.storage,
      use(o.source),
    ),
    ForeignCall o => ForeignCall(
      use(o.address),
      o.prototype,
      o.arguments.map(use),
    ),
  };

  @override
  Effects get effects => switch (this) {
    ForeignName() || ForeignSlot() => .none,
    ForeignRead() => const Effects(reads: [.native]),
    ForeignWrite() => const Effects(writes: [.native], result: .none),
    // C reaches the collector only through a callback, and the driver puts
    // calls that say so around such a call.
    ForeignCall(:final prototype) =>
      prototype.result.storage.format == .aggregate
          ? const Effects.call(collects: false, result: .frame)
          : const Effects.call(collects: false),
  };
}

/// A process may itself provide [service] with the declared native ABI.
final class ForeignName(final String text, {final Declaration? service})
    extends ForeignOp;

/// A private zero word until first resolution. A successful address and
/// its library then remain valid for the lifetime of the command.
final class ForeignSlot(final String symbol) extends ForeignOp;

final class ForeignRead(
  final ValueId base,
  final int offset,
  final ForeignStorage storage,
) extends ForeignOp;

final class ForeignWrite(
  final ValueId base,
  final int offset,
  final ForeignStorage storage,
  final ValueId source,
) extends ForeignOp;

final class ForeignCall(
  final ValueId address,
  final ForeignPrototype prototype,
  Iterable<ValueId> operands,
) extends ForeignOp {
  final List<ValueId> arguments = .unmodifiable(operands);
}
