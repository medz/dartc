part of '../mir.dart';

sealed class ByteListOp() extends MirOp {
  @override
  ByteListOp withInputs(ValueId Function(ValueId) use) => switch (this) {
    NewByteList o => NewByteList(o.classTag, use(o.length)),
    ScanBytes o => ScanBytes(
      use(o.list),
      use(o.start),
      use(o.length),
      o.binary,
    ),
    CountZeroBytes o => CountZeroBytes(
      use(o.list),
      use(o.start),
      use(o.length),
    ),
    FillBits o => FillBits(
      use(o.list),
      use(o.start),
      use(o.last),
      use(o.step),
      o.bit,
    ),
    ReadByte o => ReadByte(use(o.list), use(o.index)),
    WriteByte o => WriteByte(use(o.list), use(o.index), use(o.value)),
  };

  @override
  Effects get effects => switch (this) {
    NewByteList(:final classTag) => .allocation([
      (tag: classTag, fields: 0, stride: 1),
    ]),
    ScanBytes() ||
    CountZeroBytes() ||
    ReadByte() => const Effects(reads: [.bytes]),
    FillBits() || WriteByte() => const Effects(writes: [.bytes], result: .none),
  };
}

/// A fixed count of zeroed bytes with no outgoing edges. A successful
/// allocation fits the address space, including the header and padding.
final class NewByteList(final int classTag, final ValueId length)
    extends ByteListOp;

/// First zero at or after start. Stop at length, leaving a start
/// already beyond the end unchanged.
final class ScanBytes(
  final ValueId list,
  final ValueId start,
  final ValueId length,
  final bool binary,
) extends ByteListOp;

/// Count zeros from an in-bounds index through the last binary byte.
final class CountZeroBytes(
  final ValueId list,
  final ValueId start,
  final ValueId length,
) extends ByteListOp;

/// Write a constant bit at each index of an in-bounds progression in
/// a private binary list. A zero stride repeats the same store forever.
final class FillBits(
  final ValueId list,
  final ValueId start,
  final ValueId last,
  final ValueId step,
  final int bit,
) extends ByteListOp;

/// Index checks precede access. Stores truncate to the low byte.
final class ReadByte(final ValueId list, final ValueId index)
    extends ByteListOp;

final class WriteByte(
  final ValueId list,
  final ValueId index,
  final ValueId value,
) extends ByteListOp;

/// Words of a list's storage. Index checks precede every access.
sealed class ArrayOp() extends MirOp {
  @override
  ArrayOp withInputs(ValueId Function(ValueId) use) => switch (this) {
    NewArray o => NewArray(o.classTag, use(o.length), reference: o.reference),
    ExtendArray o => ExtendArray(
      o.classTag,
      use(o.source),
      use(o.count),
      use(o.length),
      bytes: o.bytes,
      reference: o.reference,
    ),
    ReadElement o => ReadElement(
      use(o.array),
      use(o.index),
      reference: o.reference,
    ),
    WriteElement o => WriteElement(
      use(o.array),
      use(o.index),
      use(o.value),
      reference: o.reference,
    ),
  };

  @override
  Effects get effects => switch (this) {
    NewArray(:final classTag, :final reference) => .allocation([
      (tag: classTag, fields: 0, stride: reference ? 8 : 1),
    ]),
    ExtendArray(:final classTag, :final reference) => .allocation(
      [(tag: classTag, fields: 0, stride: reference ? 8 : 1)],
      reads: const [.elements, .bytes],
    ),
    ReadElement() => const Effects(reads: [.elements]),
    WriteElement() => const Effects(writes: [.elements], result: .none),
  };
}

/// A nonnegative number of zero words. The collector traces every word of
/// an array of [reference]s and never reads one of raw scalars.
final class NewArray(
  final int classTag,
  final ValueId length, {
  required final bool reference,
}) extends ArrayOp;

/// A new array with the first [count] elements of [source], followed by
/// zeros up to [length]. Elements are [bytes] wide. Without elements to
/// copy, [source] may be null.
final class ExtendArray(
  final int classTag,
  final ValueId source,
  final ValueId count,
  final ValueId length, {
  required final int bytes,
  required final bool reference,
}) extends ArrayOp;

final class ReadElement(
  final ValueId array,
  final ValueId index, {
  required final bool reference,
}) extends ArrayOp;

final class WriteElement(
  final ValueId array,
  final ValueId index,
  final ValueId value, {
  required final bool reference,
}) extends ArrayOp;
