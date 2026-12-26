part of '../mir.dart';

sealed class ByteListOp() extends MirOp {
  @override
  ByteListOp _reading(ValueId Function(ValueId) use) => switch (this) {
    NewByteList o => NewByteList(
      o.classTag,
      use(o.length),
      storage: o.storage,
      cleared: o.cleared,
      named: o.named,
    ),
    ReadByte o => ReadByte(use(o.list), use(o.index)),
    WriteByte o => WriteByte(use(o.list), use(o.index), use(o.value)),
  };

  @override
  Object get form => switch (this) {
    NewByteList o => (NewByteList, o.classTag, o.storage, o.cleared, o.named),
    ReadByte() || WriteByte() => runtimeType,
  };

  @override
  Effects get effects => switch (this) {
    NewByteList(storage: .frame) => .local,
    NewByteList(:final classTag) => .allocation([
      HeapShape(classTag, stride: 1),
    ]),
    ReadByte() => const Effects(reads: [.bytes]),
    WriteByte() => const Effects(writes: [.bytes], result: .none),
  };
}

/// A fixed count of bytes with no outgoing edges. They are zero if [cleared],
/// and otherwise each is written before it is read. A successful allocation
/// fits the address space, including the header and padding. One in the frame
/// has a constant length. If they are [named], the program may keep their
/// address apart from the object.
final class NewByteList(
  final int classTag,
  final ValueId length, {
  final InstanceStorage storage = .heap,
  final bool cleared = true,
  final bool named = false,
}) extends ByteListOp;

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
  ArrayOp _reading(ValueId Function(ValueId) use) => switch (this) {
    NewArray o => NewArray(
      o.classTag,
      use(o.length),
      reference: o.reference,
      cleared: o.cleared,
    ),
    GrowArray o => GrowArray(
      use(o.array),
      use(o.length),
      use(o.used),
      use(o.releases),
      classTag: o.classTag,
      bytes: o.bytes,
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
    ElementCount o => ElementCount(use(o.array), bytes: o.bytes),
    MoveElements o => MoveElements(
      use(o.to),
      use(o.at),
      use(o.from),
      use(o.start),
      use(o.count),
      reference: o.reference,
    ),
    ClearElements o => ClearElements(use(o.array), use(o.start), use(o.count)),
  };

  @override
  Object get form => switch (this) {
    NewArray(:final classTag, :final reference, :final cleared) => (
      NewArray,
      classTag,
      reference,
      cleared,
    ),
    GrowArray(:final classTag, :final bytes) => (GrowArray, classTag, bytes),
    ReadElement(:final reference) => (ReadElement, reference),
    WriteElement(:final reference) => (WriteElement, reference),
    ElementCount(:final bytes) => (ElementCount, bytes),
    MoveElements(:final reference) => (MoveElements, reference),
    ClearElements() => ClearElements,
  };

  @override
  Effects get effects => switch (this) {
    NewArray(:final classTag, :final reference) => .allocation([
      HeapShape(classTag, stride: reference ? 8 : 1),
    ]),
    GrowArray(:final classTag, :final bytes) => Effects(
      reads: const [.elements],
      writes: const [.elements],
      allocates: [HeapShape(classTag, stride: bytes == null ? 8 : 1)],
      collects: true,
    ),
    ReadElement() => const Effects(reads: [.elements]),
    ElementCount() => .none,
    MoveElements() => const Effects(
      reads: [.elements],
      writes: [.elements],
      result: .none,
    ),
    WriteElement() ||
    ClearElements() => const Effects(writes: [.elements], result: .none),
  };
}

/// A nonnegative number of words, which are zero if [cleared]. The collector
/// traces every word of an array of [reference]s, so all those of one that is
/// not have to be written before it runs. It never reads a word of raw scalars.
final class NewArray(
  final int classTag,
  final ValueId length, {
  required final bool reference,
  final bool cleared = true,
}) extends ArrayOp;

/// [array] with [length] elements, or another array that starts with the first
/// [used] of its elements. References beyond those are null and other elements
/// are not set. The memory of an [array] that is not the result is given back if
/// [releases] is true, and nothing reads or writes it after that. Each element
/// has [bytes] bytes, or is a reference if that is null.
final class GrowArray(
  final ValueId array,
  final ValueId length,
  final ValueId used,
  final ValueId releases, {
  required final int classTag,
  required final int? bytes,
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

/// How many elements an array or a list of bytes has. An array of references
/// counts them itself. Another one counts its bytes, of which each element
/// has [bytes], a power of two.
final class ElementCount(final ValueId array, {required final int bytes})
    extends ArrayOp;

/// Moves [count] words of [from] to [at]. The ranges are in bounds, and may
/// overlap if both arrays are the same.
final class MoveElements(
  final ValueId to,
  final ValueId at,
  final ValueId from,
  final ValueId start,
  final ValueId count, {
  required final bool reference,
}) extends ArrayOp;

/// Sets [count] words of [array] to zero.
final class ClearElements(
  final ValueId array,
  final ValueId start,
  final ValueId count,
) extends ArrayOp;
