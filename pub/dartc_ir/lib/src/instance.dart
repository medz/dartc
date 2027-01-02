part of '../mir.dart';

/// Objects with fields.
sealed class InstanceOp() extends MirOp {
  @override
  InstanceOp _reading(ValueId Function(ValueId) use) => switch (this) {
    ConstantReference() || NewInstance() => this,
    NewChain o => NewChain(use(o.length), o.classTag, o.link, o.values),
    ClassTag o => ClassTag(use(o.receiver), usual: o.usual),
    CloneInstance o => CloneInstance(use(o.receiver)),
    IdentityHash o => IdentityHash(use(o.receiver)),
    ReadField o => ReadField(
      use(o.receiver),
      o.field,
      reference: o.reference,
      size: o.size,
      weak: o.weak,
    ),
    WriteField o => WriteField(
      use(o.receiver),
      o.field,
      use(o.value),
      reference: o.reference,
      size: o.size,
      memo: o.memo,
      isUpper: o.isUpper,
    ),
    KeepAlive o => KeepAlive(use(o.value)),
  };

  @override
  Object get form => switch (this) {
    ConstantReference(:final symbol) => (ConstantReference, symbol),
    NewInstance(:final classTag, :final fields, :final storage, traced: []) => (
      NewInstance,
      classTag,
      fields,
      storage,
    ),
    NewInstance() || NewChain() => this,
    ClassTag() ||
    CloneInstance() ||
    IdentityHash() ||
    KeepAlive() => runtimeType,
    ReadField o => (ReadField, o.field, o.reference, o.size, o.weak),
    WriteField o => (
      WriteField,
      o.field,
      o.reference,
      o.size,
      o.memo,
      o.isUpper,
    ),
  };

  @override
  Effects get effects => switch (this) {
    ConstantReference() || ClassTag() || IdentityHash() => .none,
    KeepAlive() => const Effects(result: .none),
    NewInstance(storage: .frame) => .local,
    NewInstance(:final classTag, :final fields) => .allocation([
      HeapShape(classTag!, fields: fields),
    ]),
    NewChain(:final classTag, :final values) => .allocation([
      HeapShape(classTag, fields: values.length),
    ]),
    CloneInstance() => const Effects(
      reads: [.fields, .elements, .bytes],
      collects: true,
    ),
    ReadField() => const Effects(reads: [.fields]),
    WriteField() => const Effects(writes: [.fields], result: .none),
  };
}

/// Where a fresh instance lives.
enum InstanceStorage() {
  /// Borrowed within the activation that creates it.
  frame,

  /// Collected once unreachable.
  heap,

  /// The frame unless the instance can outlive it, which the driver decides
  /// for the closed program before lowering.
  unlessEscaping,
}

/// The canonical address of an immutable object outside the heap.
final class ConstantReference(final String symbol, {final String? text})
    extends InstanceOp;

final class NewInstance(
  final int? classTag,
  final int fields, {
  final InstanceStorage storage = .frame,

  /// The fields of one in the frame that hold objects.
  final List<int> traced = const [],
}) extends InstanceOp;

/// A null-terminated sequence of fresh instances. The first instance built
/// has index one, and its link is null. Each later link points back to the
/// previous instance. The result is the last instance or null at zero.
final class NewChain(
  final ValueId length,
  final int classTag,
  final int link,
  List<int?> values,
) extends InstanceOp {
  /// Other fields hold their constant word, or the index for a null entry.
  final List<int?> values = .unmodifiableOf(values);
}

/// The number of the class of an object.
final class ClassTag(
  final ValueId receiver, {

  /// The one that most objects have which get here, if that is known.
  final int? usual,
}) extends InstanceOp;

/// The identity hash of a non-null object with a stable address.
final class IdentityHash(final ValueId receiver) extends InstanceOp;

/// Allocates a shallow copy of [receiver] with the same class tag and payload
/// words. The copy is fresh and independent of [receiver].
final class CloneInstance(final ValueId receiver) extends InstanceOp;

/// An access to a field of an object that has at least [size] fields.
sealed class FieldAccess(
  final ValueId receiver,
  final int field, {
  required final bool reference,
  required final int size,
}) extends InstanceOp {
  /// The same access where [size] is all that is known.
  FieldAccess sized(int size) => switch (this) {
    ReadField o => ReadField(
      receiver,
      field,
      reference: o.reference,
      size: size,
      weak: o.weak,
    ),
    WriteField o => WriteField(
      receiver,
      field,
      o.value,
      reference: o.reference,
      size: size,
      memo: o.memo,
      isUpper: o.isUpper,
    ),
  };
}

/// Reads a field, which holds a heap [reference] or a scalar. The collector
/// can clear a [weak] one.
final class ReadField(
  super.receiver,
  super.field, {
  super.reference = false,
  super.size = 0,
  final bool weak = false,
}) extends FieldAccess;

/// A store of a reference must tell the collector when an old object comes
/// to name a young one. A [memo] keeps what its reader would find again from
/// what never changes. One that [isUpper] writes the second half of sixteen
/// bytes, which others read at once: that waits long for two stores.
final class WriteField(
  super.receiver,
  super.field,
  final ValueId value, {
  super.reference = false,
  super.size = 0,
  final bool memo = false,
  final bool isUpper = false,
}) extends FieldAccess;

/// A lexical use after the last expression in a Finalizable scope.
final class KeepAlive(final ValueId value) extends InstanceOp;
