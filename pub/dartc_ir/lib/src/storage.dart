part of '../mir.dart';

sealed class ByteListOp() extends MirOp;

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

ByteListOp _mapByteList(ByteListOp op, ValueId Function(ValueId) id) =>
    switch (op) {
      FillBits b => FillBits(
        id(b.list),
        id(b.start),
        id(b.last),
        id(b.step),
        b.bit,
      ),
      NewByteList b => NewByteList(b.classTag, id(b.length)),
      ScanBytes b => ScanBytes(id(b.list), id(b.start), id(b.length), b.binary),
      CountZeroBytes b => CountZeroBytes(id(b.list), id(b.start), id(b.length)),
      ReadByte b => ReadByte(id(b.list), id(b.index)),
      WriteByte b => WriteByte(id(b.list), id(b.index), id(b.value)),
    };

/// Words of a list's storage. Index checks precede every access.
sealed class ArrayOp() extends MirOp;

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

ArrayOp _mapArray(ArrayOp op, ValueId Function(ValueId) id) => switch (op) {
  NewArray a => NewArray(a.classTag, id(a.length), reference: a.reference),
  ExtendArray a => ExtendArray(
    a.classTag,
    id(a.source),
    id(a.count),
    id(a.length),
    bytes: a.bytes,
    reference: a.reference,
  ),
  ReadElement a => ReadElement(
    id(a.array),
    id(a.index),
    reference: a.reference,
  ),
  WriteElement a => WriteElement(
    id(a.array),
    id(a.index),
    id(a.value),
    reference: a.reference,
  ),
};
