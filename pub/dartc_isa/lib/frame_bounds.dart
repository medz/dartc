part of 'allocation.dart';

/// A frame record and at most one word per LIR value, for its spill or a
/// distinct saved register, plus storage borrowed by callees. Count
/// even tail transfers and frameless leaves as full calls for this bound.
int integerFrameBound(LirFunction body) {
  final function = separateProducts(body);
  var bytes = 8 * function.valueLimit;
  var captures = false;
  for (final block in function.blocks) {
    for (final (_, op) in block.definitions) {
      if (op is StackArguments) bytes += op.outgoing;
      if (op is StackSpace) bytes += (op.bytes + 7) & -8;
      if (op is CallDirect) {
        // No bank passes fewer than six arguments or returns fewer than
        // seven results in registers.
        final arguments = op.arguments.length - 6;
        final results = op.signature.resultLanes.length - 7;
        bytes += 16 * ((max(0, max(arguments, results)) + 1) ~/ 2);
      }
      if (op is CallDirect && (op.capture?.isNotEmpty ?? true)) captures = true;
    }
  }
  // Captured words can be live in the caller alone. The map has
  // sixteen save codes, one per preserved word register.
  if (captures) bytes += 16 * 8;
  return 16 + ((bytes + 15) & -16);
}

bool _readsDoubles(WordOp op) =>
    op is BinaryF64 ||
    op is BinaryLanes ||
    (op is RepeatLane && op.floating) ||
    op is ProductF64 ||
    op is SqrtF64 ||
    op is RoundF64 ||
    op is F64ToSignedI64 ||
    op is LessF64 ||
    op is ConvertFloat;

bool _producesDouble(WordOp op) =>
    op is ProductF64 ||
    op is BinaryF64 ||
    op is ConvertFloat ||
    op is LaneOp ||
    op is LoadF64 ||
    (op is CallAddress && (op.abi?.returnsDouble ?? false)) ||
    op is SqrtF64 ||
    op is RoundF64 ||
    op is SignedI64ToF64 ||
    (op is CallDirect && op.signature.returnsDouble);
