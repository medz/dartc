part of '../ssa.dart';

/// What an operation states about itself, so that no other file has to list
/// operations to learn it.
abstract interface class Operation() {
  /// The values it reads, in order.
  List<ValueId> get inputs;
  Effects get effects;

  /// The functions of the program that it names.
  List<Declaration> get callees;
}

enum Result() {
  /// Nothing, so no operation may name it. It runs for its effect.
  none,

  /// A word that stays valid.
  value,

  /// The address of storage in this frame, which the operation makes again
  /// each time it runs.
  frame,
}

/// Memory that one operation can change and another can see. What never
/// changes is not listed: the class of an object, a box, a String, a record
/// and the arguments of the command.
enum MemoryKind() {
  fields,
  elements,
  bytes,
  cells,
  variables,
  native,
  output,
}

/// Objects of one class: a number of [fields], or a payload whose [stride]
/// is 8 where the collector traces every word and 1 where it reads none.
final class const HeapShape(
  final int tag, {
  final int fields = 0,
  final int? stride,
});

/// What an operation gives and what else it can do. Each entry is an upper
/// bound.
final class const Effects({
  final Result result = .value,
  final List<MemoryKind> reads = const [],
  final List<MemoryKind> writes = const [],

  /// What it can put in the heap for the program to keep.
  final List<HeapShape> allocates = const [],

  /// The collector can run, before a new object if there is one. It can
  /// clear a weak field and make every young object old.
  final bool collects = false,

  /// It runs a Dart or C function, which can do anything, also throw.
  /// Whoever knows the callee can say less. Nothing else throws.
  final bool calls = false,
}) {
  const new allocation(List<HeapShape> shapes)
    : this(allocates: shapes, collects: true);

  const new call({bool collects = true, Result result = .value})
    : this(
        result: result,
        reads: MemoryKind.values,
        writes: MemoryKind.values,
        collects: collects,
        calls: true,
      );

  static const none = Effects();
  static const local = Effects(result: .frame);
}

/// Where a number that is not whole goes to become whole.
enum Rounding() {
  down,
  up,
  towardZero,

  /// The nearest one, or of two the one further from zero.
  nearest,
}
