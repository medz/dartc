part of '../allocation.dart';

/// A frame record and at most one word per LIR value, or two for lanes, for its
/// spill or a distinct saved register, plus the storage that callees borrow. A bank that
/// saves whole vectors has a second word for each. Count even tail transfers
/// and frameless leaves as full calls for this bound.
int integerFrameBound(LirFunction body, RegisterFile registers) {
  final function = separateProducts(body);
  final RegisterFile(:bank, :homeWords) = registers;
  // A part of a larger function keeps the numbers that its values had there.
  var words = lanesOf(function).length;
  for (final block in function.blocks) {
    words += block.parameters.length + block.definitions.length;
  }
  var bytes = 8 * (words + bank.length - bank.toSet().length);
  var outgoing = 8 * (homeWords ?? 0);
  void pass(List<Location> places) {
    for (final at in places) {
      outgoing = max(outgoing, 8 * ((at.outgoingWord ?? -1) + 1));
    }
  }

  var captures = false;
  for (final block in function.blocks) {
    for (final (_, op) in block.definitions) {
      if (op is StackArguments) outgoing = max(outgoing, op.outgoing);
      if (op is StackSpace) bytes += (op.bytes + 7) & -8;
      if (op
          case CallDirect(:final arguments, :final signature) ||
              CallAddress(:final arguments, abi: final signature?)) {
        pass(registers.arguments(arguments.length, signature));
        pass(registers.results(signature));
      }
      if (op is CallDirect && (op.capture?.isNotEmpty ?? true) ||
          RegisterAllocation._leadsBack(op)) {
        captures = true;
      }
    }
  }
  // Captured words can be live in the caller alone. The map has
  // sixteen save codes, one per preserved word register.
  if (captures) bytes += 16 * 8;
  return 16 + ((bytes + outgoing + 15) & -16);
}

bool _readsDoubles(WordOp op) =>
    op is BinaryF64 ||
    op is BinaryLanes ||
    op is JoinWords ||
    op is ShuffleLanes ||
    op is RootLanes ||
    op is WidenLanes ||
    op is NarrowLanes ||
    op is SelectLanes ||
    op is HighLanes ||
    op is SwapLanes ||
    op is LaneWord ||
    op is LaneSigns ||
    op is SumHalves ||
    (op is RepeatLane && op.floating) ||
    op is ProductF64 ||
    op is SqrtF64 ||
    op is RoundF64 ||
    op is F64ToSignedI64 ||
    op is CompareF64 ||
    op is ConvertFloat;

bool _producesDouble(WordOp op) =>
    op is ProductF64 ||
    op is BinaryF64 ||
    op is ConvertFloat ||
    op is LaneOp ||
    (op is LaneWord && op.floating) ||
    (op is CallAddress && (op.abi?.returnsDouble ?? false)) ||
    op is SqrtF64 ||
    op is RoundF64 ||
    op is SignedI64ToF64 ||
    (op is CallDirect && op.signature.returnsDouble);
