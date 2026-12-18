import 'ssa.dart';

/// Operations on Dart values. An `int` is a 64-bit two's complement integer,
/// as on every native target.
typedef MirFunction = FunctionBody<MirOp>;

/// An instance's trace uses field indices. Lowering assigns byte offsets.
typedef InstanceEdges = ({List<int> strong, WeakFields? weak});

/// The key and value of a property are both omitted from strong tracing.
/// Only the key can make the value reachable. A finalization token in Dart
/// remains an ordinary strong field of its registration.
final class WeakFields {
  new reference(int target) : slots = [target], native = null;
  new property(int key, int value) : slots = [key, value], native = null;
  new event(int target, int detach, int owner)
    : slots = [target, detach, owner],
      native = null;
  new attachment({
    required int target,
    required int detach,
    required int owner,
    required int callback,
    required int token,
    required int charge,
  }) : slots = [target, detach, owner],
       native = (callback: callback, token: token, charge: charge);

  final List<int> slots;
  final ({int callback, int token, int charge})? native;

  bool get dartEvent => slots.length == 3 && native == null;
}

/// An Expando and its successors each hold one conditional property.
const propertyEntry = (key: 0, value: 1, next: 2);
const readProperty = (library: 'dartc:runtime', name: 'readProperty');
const updateProperty = (library: 'dartc:runtime', name: 'updateProperty');
const propertyRead = CallSignature(references: {0, 1}, returnsReference: true);
const propertyUpdate = CallSignature(references: {0, 1, 2});

/// Write one UTF-8 string followed by a line feed in the root zone.
const consoleLine = (library: 'dartc:runtime', name: 'consoleLine');

/// A command borrows its zero-terminated argument bytes until it exits.
const parseArgument = (library: 'dartc:runtime', name: 'parseArgument');
const commandError = (library: 'dartc:runtime', name: 'commandError');

/// The first field of either the owner or a registration is its successor.
const eventOwner = (next: 0, callback: 1);
const eventEntry = (next: 0, token: 1, target: 2, detach: 3, owner: 4);
const detachEvents = (library: 'dartc:runtime', name: 'detachEvents');

/// A native registration owns an untraced address and a charge. Neither
/// the owner nor the key keeps the watched object alive.
const resourceEntry = (
  target: 0,
  detach: 1,
  owner: 2,
  callback: 3,
  token: 4,
  charge: 5,
);
final resourceFields = WeakFields.attachment(
  target: resourceEntry.target,
  detach: resourceEntry.detach,
  owner: resourceEntry.owner,
  callback: resourceEntry.callback,
  token: resourceEntry.token,
  charge: resourceEntry.charge,
);
const registerResource = (library: 'dartc:runtime', name: 'retainRegistration');
const settleResources = (library: 'dartc:runtime', name: 'settleResources');
const accountExternal = (library: 'dartc:runtime', name: 'externalBytes');
const nativeAllocate = (library: 'libc', name: 'malloc');
const nativeFree = (library: 'libc', name: 'free');

sealed class MirOp();

final class IntLiteral(final int value) extends MirOp;

final class NullLiteral() extends MirOp;

final class StringLiteral(final String text) extends MirOp;

/// The canonical address of an immutable object outside the heap.
final class ConstantReference(final String symbol, {final String? text})
    extends MirOp;

/// Converts a native Dart integer to its decimal string.
final class IntToString(final ValueId value) extends MirOp;

/// Literal text before, between and after decimal integers.
/// Like IntToString the result is borrowed from the caller's frame.
final class IntegerText(Iterable<String> literals, Iterable<ValueId> values)
    extends MirOp {
  final List<String> literals = .unmodifiable(literals);
  final List<ValueId> values = .unmodifiable(values);
}

final class IntToDouble(final ValueId value) extends MirOp;

/// The square root of a double under the dart:math contract.
final class DoubleSqrt(final ValueId value) extends MirOp;

final class IsNull(final ValueId value) extends MirOp;

/// A lexical use after the last expression in a Finalizable scope.
final class KeepAlive(final ValueId value) extends MirOp;

final class FunctionReference(final Declaration target) extends MirOp;

/// Invokes a resolved function value with positional arguments.
final class Invoke(final ValueId function, Iterable<ValueId> arguments)
    extends MirOp {
  final List<ValueId> arguments = .unmodifiable(arguments);
}

sealed class BinaryWord(final ValueId left, final ValueId right) extends MirOp;

/// The sum, wrapped to 64 bits.
final class IntAdd(super.left, super.right) extends BinaryWord;

final class IntSubtract(super.left, super.right) extends BinaryWord;

final class IntMultiply(super.left, super.right) extends BinaryWord;

final class IntAnd(super.left, super.right) extends BinaryWord;

final class DoubleEquals(super.left, super.right) extends BinaryWord;

final class IntDoubleEquals(super.left, super.right) extends BinaryWord;

/// Euclidean remainder. The divisor has been proved strictly positive.
final class IntModulo(super.left, super.right) extends BinaryWord;

/// A checked, nonnegative count. Shifting out all bits yields zero.
final class IntShiftLeft(super.left, super.right) extends BinaryWord;

final class IntLess(super.left, super.right) extends BinaryWord;

/// Identity of two references, or equality of two unboxed scalar words.
final class WordEquals(super.left, super.right) extends BinaryWord;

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

final class NewInstance(
  final int? classTag,
  final int fields, {
  final InstanceStorage storage = .frame,
}) extends MirOp;

/// A null-terminated sequence of fresh instances. The first instance built
/// has index one, and its link is null. Each later link points back to the
/// previous instance. The result is the last instance or null at zero.
final class NewChain(
  final ValueId length,
  final int classTag,
  final int link,
  List<int?> values,
) extends MirOp {
  /// Other fields hold their constant word, or the index for a null entry.
  final List<int?> values = .unmodifiable(values);
}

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

ByteListOp _mapByteList(
  ByteListOp op,
  ValueId Function(ValueId) value,
) => switch (op) {
  FillBits(:final list, :final start, :final last, :final step, :final bit) =>
    FillBits(value(list), value(start), value(last), value(step), bit),
  NewByteList(:final classTag, :final length) => NewByteList(
    classTag,
    value(length),
  ),
  ScanBytes(:final list, :final start, :final length) => ScanBytes(
    value(list),
    value(start),
    value(length),
    op.binary,
  ),
  CountZeroBytes(:final list, :final start, :final length) => CountZeroBytes(
    value(list),
    value(start),
    value(length),
  ),
  ReadByte(:final list, :final index) => ReadByte(value(list), value(index)),
  WriteByte(:final list, :final index, value: final id) => WriteByte(
    value(list),
    value(index),
    value(id),
  ),
};

extension AllocationSite on MirOp {
  bool get allocates => this is JoinStrings || heapAllocation != null;

  ({int tag, int fields})? get heapAllocation => switch (this) {
    NewInstance(storage: .heap, :final classTag?, :final fields) => (
      tag: classTag,
      fields: fields,
    ),
    NewByteList(:final classTag) => (tag: classTag, fields: 0),
    ToGeneral(:final boxTag?) => (tag: boxTag, fields: 1),
    NewChain(:final classTag, :final values) => (
      tag: classTag,
      fields: values.length,
    ),
    _ => null,
  };
}

/// Scalar cells owned by this activation. The address may be lent to a callee.
final class NewCells(final int count) extends MirOp;

final class ReadCell(final ValueId area, final int slot) extends MirOp;

final class WriteCell(final ValueId area, final int slot, final ValueId value)
    extends MirOp;

final class ClassTag(final ValueId receiver) extends MirOp;

/// The identity hash of a non-null object with a stable address.
final class IdentityHash(final ValueId receiver) extends MirOp;

/// Reads a field, which holds a heap [reference] or a scalar.
final class ReadField(
  final ValueId receiver,
  final int field, {
  final bool reference = false,
}) extends MirOp;

/// A store of a reference must tell the collector when an old object comes
/// to name a young one.
final class WriteField(
  final ValueId receiver,
  final int field,
  final ValueId value, {
  final bool reference = false,
}) extends MirOp;

/// Field values in positional then named order, after source-order evaluation.
final class ConstructRecord(Iterable<ValueId> fields) extends MirOp {
  final List<ValueId> fields = .unmodifiable(fields);
}

/// Reads a field at its index in the record's shape.
final class ProjectRecord(final ValueId record, final int index) extends MirOp;

/// A word of a library variable in the current isolate. A lazy variable
/// also has a word recording whether it has been bound.
typedef BindingWord = ({Declaration getter, bool bound});

final class ReadBinding(final BindingWord word) extends MirOp;

final class WriteBinding(final BindingWord word, final ValueId value)
    extends MirOp;

final class ListLength(final ValueId list) extends MirOp;

/// Borrowed string after the caller's count and index checks.
final class ArgumentAt(final ValueId list, final ValueId index) extends MirOp;

/// Calls a top-level function with positional arguments.
final class StaticCall(
  final Declaration target,
  Iterable<ValueId> arguments, {
  final CallSignature signature = const CallSignature(),
}) extends MirOp {
  final List<ValueId> arguments = .unmodifiable(arguments);
}

extension MirCalls on MirFunction {
  /// Record arguments whose fields a direct or indirect callee can read.
  Iterable<ValueId> get borrowedArguments sync* {
    for (final block in blocks) {
      for (final (_, op) in block.definitions) {
        switch (op) {
          case StaticCall(:final signature, :final arguments):
            for (final i in signature.recordParameters.keys) {
              yield arguments[i];
            }
          case Invoke(:final arguments):
            yield* arguments;
          default:
            break;
        }
      }
    }
  }

  Iterable<BindingWord> get bindingWords sync* {
    for (final block in blocks) {
      for (final (_, op) in block.definitions) {
        if (op case ReadBinding(:final word) || WriteBinding(:final word)) {
          yield word;
        }
      }
    }
  }

  /// A fresh set of the declarations this function calls or references.
  Set<Declaration> get callees => {
    for (final block in blocks)
      for (final (_, operation) in block.definitions)
        if (operation
            case StaticCall(:final target) || FunctionReference(:final target))
          target,
  };
}

/// Scalar operations that do not throw locally. Calls still depend on the callee.
bool isNonthrowingScalarOp(MirOp op) => switch (op) {
  IntLiteral() ||
  NullLiteral() ||
  IntToDouble() ||
  DoubleSqrt() ||
  IntAdd() ||
  IntSubtract() ||
  IntMultiply() ||
  IntAnd() ||
  IntShiftLeft() ||
  IntModulo() ||
  DoubleEquals() ||
  IntDoubleEquals() ||
  WordEquals() ||
  IntLess() ||
  IsNull() ||
  KeepAlive() ||
  NewInstance() ||
  NewChain() ||
  ByteListOp() ||
  NewCells() ||
  ReadCell() ||
  WriteCell() ||
  ClassTag() ||
  IdentityHash() ||
  ReadField() ||
  WriteField() ||
  ConstructRecord() ||
  ProjectRecord() ||
  StaticCall() ||
  ReadBinding() ||
  WriteBinding() => true,
  _ => false,
};

/// The SSA values read by an operation, in order.
Iterable<ValueId> mirInputs(MirOp op) => switch (op) {
  IntLiteral() ||
  NullLiteral() ||
  StringLiteral() ||
  ConstantReference() ||
  FunctionReference() ||
  NewInstance() ||
  NewCells() ||
  ReadBinding() => const [],
  ToGeneral(:final value) ||
  FromGeneral(:final value) ||
  ValueTag(:final value) ||
  Utf8View(:final value) => [value],
  NewChain(:final length) || NewByteList(:final length) => [length],
  ReadByte(:final list, :final index) => [list, index],
  ScanBytes(:final list, :final start, :final length) ||
  CountZeroBytes(
    :final list,
    :final start,
    :final length,
  ) => [list, start, length],
  FillBits(:final list, :final start, :final last, :final step) => [
    list,
    start,
    last,
    step,
  ],
  WriteByte(:final list, :final index, :final value) => [list, index, value],
  IdentityHash(:final receiver) ||
  ClassTag(:final receiver) ||
  ReadField(:final receiver) => [receiver],
  WriteField(:final receiver, :final value) => [receiver, value],
  ReadCell(:final area) => [area],
  WriteCell(:final area, :final value) => [area, value],
  IntegerText(:final values) || JoinStrings(:final values) => values,
  WriteBinding(:final value) ||
  KeepAlive(:final value) ||
  IntToString(:final value) ||
  IntToDouble(:final value) ||
  DoubleSqrt(:final value) ||
  IsNull(:final value) => [value],
  Invoke(:final function, :final arguments) => [function, ...arguments],
  BinaryWord(:final left, :final right) => [left, right],
  ConstructRecord(:final fields) => fields,
  ProjectRecord(:final record) => [record],
  ListLength(:final list) => [list],
  ArgumentAt(:final list, :final index) => [list, index],
  StaticCall(:final arguments) => arguments,
};

/// Rewrites SSA inputs while preserving the operation and its effects.
MirOp mapMirInputs(MirOp op, ValueId Function(ValueId) value) => switch (op) {
  IntLiteral() ||
  NullLiteral() ||
  StringLiteral() ||
  ConstantReference() ||
  FunctionReference() ||
  NewInstance() ||
  NewCells() ||
  ReadBinding() => op,
  KeepAlive(value: final id) => KeepAlive(value(id)),
  NewChain(:final length, :final classTag, :final link, :final values) =>
    NewChain(value(length), classTag, link, values),
  ByteListOp() => _mapByteList(op, value),
  GeneralOp() => _mapGeneral(op, value),
  ReadCell(:final area, :final slot) => ReadCell(value(area), slot),
  WriteCell(:final area, :final slot, value: final id) => WriteCell(
    value(area),
    slot,
    value(id),
  ),
  IdentityHash(:final receiver) => IdentityHash(value(receiver)),
  ClassTag(:final receiver) => ClassTag(value(receiver)),
  ReadField(:final receiver, :final field, :final reference) => ReadField(
    value(receiver),
    field,
    reference: reference,
  ),
  WriteField(
    :final receiver,
    :final field,
    value: final id,
    :final reference,
  ) =>
    WriteField(value(receiver), field, value(id), reference: reference),
  WriteBinding(:final word, value: final id) => WriteBinding(word, value(id)),
  IntToString(value: final arg) => IntToString(value(arg)),
  IntegerText(:final literals, :final values) => IntegerText(
    literals,
    values.map(value),
  ),
  IntToDouble(value: final arg) => IntToDouble(value(arg)),
  DoubleSqrt(value: final arg) => DoubleSqrt(value(arg)),
  IsNull(value: final arg) => IsNull(value(arg)),
  Invoke(:final function, :final arguments) => Invoke(
    value(function),
    arguments.map(value),
  ),
  BinaryWord(:final left, :final right) => _binary(
    op,
    value(left),
    value(right),
  ),
  ConstructRecord(:final fields) => ConstructRecord(fields.map(value)),
  ProjectRecord(:final record, :final index) => ProjectRecord(
    value(record),
    index,
  ),
  ListLength(:final list) => ListLength(value(list)),
  ArgumentAt(:final list, :final index) => ArgumentAt(
    value(list),
    value(index),
  ),
  StaticCall(:final target, :final arguments, :final signature) => StaticCall(
    target,
    arguments.map(value),
    signature: signature,
  ),
};

BinaryWord _binary(BinaryWord op, ValueId left, ValueId right) => switch (op) {
  IntAdd() => IntAdd(left, right),
  IntSubtract() => IntSubtract(left, right),
  IntLess() => IntLess(left, right),
  IntAnd() => IntAnd(left, right),
  DoubleEquals() => DoubleEquals(left, right),
  IntDoubleEquals() => IntDoubleEquals(left, right),
  IntShiftLeft() => IntShiftLeft(left, right),
  IntModulo() => IntModulo(left, right),
  IntMultiply() => IntMultiply(left, right),
  WordEquals() => WordEquals(left, right),
};

sealed class GeneralOp() extends MirOp;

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

/// The class tag of any general value, including null, ints and bools.
final class ValueTag(final ValueId value, final GeneralTags tags)
    extends GeneralOp;

/// A new immutable String containing the UTF-16 units of each input.
/// Keep the parts separate until their last observer is known.
final class JoinStrings(Iterable<ValueId> values, final GeneralTags tags)
    extends GeneralOp {
  final List<ValueId> values = .unmodifiable(values);
}

/// The UTF-8 bytes after the count word of a result of [stringUtf8]. The
/// String must stay alive while they are borrowed.
final class Utf8View(final ValueId value) extends GeneralOp;

/// Each String service is a runtime function. Allocating ones can collect.
const stringEquals = (library: 'dartc:runtime', name: 'stringEquals');
const floatingString = (library: 'dartc:runtime', name: 'floatingString');
const integerString = (library: 'dartc:runtime', name: 'integerString');
const copyString = (library: 'dartc:runtime', name: 'copyString');
const stringUtf8 = (library: 'dartc:runtime', name: 'stringUtf8');

/// [stringUtf8] returns its argument when it is narrow ASCII, and otherwise a new UTF-8 copy with
/// the same layout, so either has a UTF-8 view after its count word.
const stringSignatures = {
  stringEquals: CallSignature(references: {0, 1}),
  integerString: CallSignature(returnsReference: true),
  floatingString: CallSignature(returnsReference: true),
  copyString: CallSignature(references: {0, 2}),
  stringUtf8: CallSignature(references: {0}, returnsReference: true),
};

/// The services that allocate a String.
const allocatingStringServices = {integerString, floatingString, stringUtf8};

GeneralOp _mapGeneral(GeneralOp op, ValueId Function(ValueId) value) =>
    switch (op) {
      ToGeneral(value: final v, :final from, :final boxTag) => ToGeneral(
        value(v),
        from,
        boxTag: boxTag,
      ),
      FromGeneral(value: final v, :final to) => FromGeneral(value(v), to),
      ValueTag(value: final v, :final tags) => ValueTag(value(v), tags),
      JoinStrings(:final values, :final tags) => JoinStrings(
        values.map(value),
        tags,
      ),
      Utf8View(value: final v) => Utf8View(value(v)),
    };
