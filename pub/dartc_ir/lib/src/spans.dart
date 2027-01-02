part of '../mir.dart';

/// Bytes at an address that a heap object or nobody owns. The owner is an
/// operand, since the address alone keeps no object alive. The caller has
/// proved that every access is inside.
sealed class SpanOp() extends MirOp {
  @override
  SpanOp _reading(ValueId Function(ValueId) use) => switch (this) {
    PayloadOf o => PayloadOf(use(o.object)),
    FinishText o => FinishText(use(o.text)),
    ReadSpan o => ReadSpan(
      use(o.owner),
      use(o.address),
      use(o.index),
      bytes: o.bytes,
      scale: o.scale,
      signed: o.signed,
      constant: o.constant,
    ),
    WriteSpan o => WriteSpan(
      use(o.owner),
      use(o.address),
      use(o.index),
      use(o.value),
      bytes: o.bytes,
      scale: o.scale,
    ),
    CopySpan o => CopySpan(
      use(o.owner),
      use(o.to),
      use(o.sourceOwner),
      use(o.from),
      use(o.count),
    ),
    FillSpan o => FillSpan(use(o.owner), use(o.to), use(o.count), use(o.value)),
    ReadShared o => ReadShared(use(o.address), bytes: o.bytes),
    WriteShared o => WriteShared(use(o.address), use(o.value), bytes: o.bytes),
  };

  @override
  Object get form => switch (this) {
    PayloadOf() || FinishText() || CopySpan() || FillSpan() => runtimeType,
    ReadShared(:final bytes) => (ReadShared, bytes),
    WriteShared(:final bytes) => (WriteShared, bytes),
    ReadSpan o => (ReadSpan, o.bytes, o.scale, o.signed, o.constant),
    WriteSpan o => (WriteSpan, o.bytes, o.scale),
  };

  @override
  Effects get effects => switch (this) {
    PayloadOf() || ReadSpan(constant: true) => .none,
    FinishText() => const Effects(reads: [.bytes]),
    ReadSpan() => const Effects(reads: [.bytes, .native]),
    WriteSpan() ||
    FillSpan() => const Effects(writes: [.bytes, .native], result: .none),
    CopySpan() => const Effects(
      reads: [.bytes, .native],
      writes: [.bytes, .native],
      result: .none,
    ),
    // Another thread may have written since the last access.
    ReadShared() => const Effects(
      reads: MemoryKind.values,
      writes: MemoryKind.values,
    ),
    WriteShared() => const Effects(
      reads: MemoryKind.values,
      writes: MemoryKind.values,
      result: .none,
    ),
  };
}

/// The address of the first byte in [object], which stays where it is while
/// anything names that.
final class PayloadOf(final ValueId object) extends SpanOp;

/// The String that [text] has become after the last write to it.
final class FinishText(final ValueId text) extends SpanOp;

/// Reads [bytes] bytes at [address] plus [scale] times [index]. They are the
/// low part of the word. Those of a String are [constant].
final class ReadSpan(
  final ValueId owner,
  final ValueId address,
  final ValueId index, {
  required final int bytes,
  final int scale = 1,
  final bool signed = false,
  final bool constant = false,
}) extends SpanOp;

final class WriteSpan(
  final ValueId owner,
  final ValueId address,
  final ValueId index,
  final ValueId value, {
  required final int bytes,
  final int scale = 1,
}) extends SpanOp;

/// Moves [count] bytes between spans that may overlap.
final class CopySpan(
  final ValueId owner,
  final ValueId to,
  final ValueId sourceOwner,
  final ValueId from,
  final ValueId count,
) extends SpanOp;

/// Writes the low byte of [value] to each of [count] bytes.
final class FillSpan(
  final ValueId owner,
  final ValueId to,
  final ValueId count,
  final ValueId value,
) extends SpanOp;

/// Reads the low [bytes] of a word at [address], which that number divides. What
/// another thread wrote before it stored them there is visible after this.
final class ReadShared(final ValueId address, {final int bytes = 8})
    extends SpanOp;

/// Stores the low [bytes] of [value] at [address], which that number divides. Who
/// finds them there with [ReadShared] also finds everything written before.
final class WriteShared(
  final ValueId address,
  final ValueId value, {
  final int bytes = 8,
}) extends SpanOp;
