import 'package:dartc_compiler/graph.dart';

import 'instruction.dart';
import 'value.dart';

/// A basic block with parameters of the given types.
final class HirBlock([Iterable<HirType> parameters = const []])
    extends BasicBlock<HirParameter, HirInstruction, HirTerminator> {
  this : super(parameters.map(HirParameter.new));
}

typedef HirEdge = BlockEdge<HirBlock, HirValue>;

/// The operation ending a block.
sealed class HirTerminator() {
  /// Values consumed here, excluding edge arguments.
  List<HirValue> get inputs;

  /// Outgoing edges in a fixed order.
  List<HirEdge> get edges => const [];

  /// The types an edge supplies before its arguments.
  List<HirType> implicit(HirEdge edge) => const [];
}

final class HirJump(final HirEdge edge) extends HirTerminator {
  @override
  List<HirValue> get inputs => const [];
  @override
  List<HirEdge> get edges => [edge];
}

final class HirBranch(
  final HirValue condition,
  final HirEdge ifTrue,
  final HirEdge ifFalse,
) extends HirTerminator {
  @override
  List<HirValue> get inputs => [condition];
  @override
  List<HirEdge> get edges => [ifTrue, ifFalse];
}

final class HirReturn([final HirValue? value]) extends HirTerminator {
  @override
  List<HirValue> get inputs => [?value];
}

/// Leaves this function by throwing to its caller.
final class HirThrow(final HirValue exception, final HirValue trace)
    extends HirTerminator {
  @override
  List<HirValue> get inputs => [exception, trace];
}

/// Performs [call] and continues on the edge matching its outcome.
///
/// The target of [onReturn] first receives the result, if any, and that of
/// [onThrow] the exception and its trace.
final class HirInvoke(
  final HirCalling call,
  final HirEdge onReturn,
  final HirEdge onThrow,
) extends HirTerminator {
  @override
  List<HirValue> get inputs => call.inputs;
  @override
  List<HirEdge> get edges => [onReturn, onThrow];
  @override
  List<HirType> implicit(HirEdge edge) =>
      identical(edge, onThrow) ? const [.reference, .reference] : [?call.type];
}

/// Ends the process, as `exit` from `dart:io` does.
final class HirExit(final HirValue code) extends HirTerminator {
  @override
  List<HirValue> get inputs => [code];
}

/// A point that execution never reaches.
final class HirUnreachable() extends HirTerminator {
  @override
  List<HirValue> get inputs => const [];
}
