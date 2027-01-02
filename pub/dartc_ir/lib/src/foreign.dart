part of '../mir.dart';

/// Even a scalar native call can observe the caller's thread. Foreign
/// memory may alias. Keep each access ordered with respect to calls.
sealed class ForeignOp() extends MirOp {
  @override
  ForeignOp _reading(ValueId Function(ValueId) use) => switch (this) {
    ForeignSlot() || TextBytes() => this,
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
    ForeignSlot() || TextBytes() => .none,
    ForeignRead() => const Effects(reads: [.native]),
    // C reaches the collector only through a callback, for which the driver
    // gives the call a record.
    ForeignCall(:final prototype, :final record) => Effects.call(
      collects: record != null,
      result: prototype.result.storage.format == .aggregate ? .frame : .value,
    ),
  };
}

/// The address of storage of the whole program that starts with zeros. One for
/// a function of C is a word until first resolution. A successful address and
/// its library then remain valid for the lifetime of the command.
final class ForeignSlot(final String symbol) extends ForeignOp;

const _staticStorage = 'dartc.static.';

/// What [ForeignSlot] names for [bytes] bytes of the variable [name]. All who
/// see the name know how many these are.
String staticSymbol(int bytes, String name) => '$_staticStorage$bytes $name';

/// The bytes of what [symbol] names, or null if [staticSymbol] did not make it.
int? staticBytes(String symbol) => symbol.startsWith(_staticStorage)
    ? int.parse(symbol.substring(_staticStorage.length, symbol.indexOf(' ')))
    : null;

/// The address of [text] in UTF-8 with a zero behind it, which nothing writes.
final class TextBytes(final String text) extends ForeignOp;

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
