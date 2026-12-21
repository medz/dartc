part of 'allocation.dart';

/// The owner calls the heap and the dispatcher separately. A dispatch
/// includes at most one synchronous scalar call at any point on this stack.
int ownerCallBound(int heap, int dispatch, Iterable<int> scalars) {
  var peak = dispatch > heap ? dispatch : heap;
  for (final bytes in scalars) {
    if (dispatch + bytes > peak) peak = dispatch + bytes;
  }
  return peak;
}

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
      if (op is CallDirect && (op.capture?.isNotEmpty ?? true)) captures = true;
    }
  }
  // Captured words can be live in the caller alone. The map has
  // sixteen save codes, one per preserved word register.
  if (captures) bytes += 16 * 8;
  return 16 + ((bytes + 15) & -16);
}

bool _readsDoubles(WordOp op) =>
    op is BinaryF64 || op is ProductF64 || op is SqrtF64 || op is ConvertFloat;

bool _producesDouble(WordOp op) =>
    op is ProductF64 ||
    op is BinaryF64 ||
    op is ConvertFloat ||
    op is LoadF64 ||
    (op is CallAddress && (op.abi?.returnsDouble ?? false)) ||
    op is SqrtF64 ||
    op is SignedI64ToF64 ||
    (op is CallDirect && op.signature.returnsDouble);

/// A slot can be reused when its interval ends. Bound simultaneous
/// word intervals by all words used outside their block, plus the peak
/// local demand of one block. Count even unused operands and both ways
/// of making a comparison (materialized, or folded into the consumer).
/// Literal words are made at their uses. Include the entire preserved bank.
int wordServiceFrameBound(LirFunction body) {
  if (body.signature.doubles.isNotEmpty || body.signature.returnsDouble) {
    return integerFrameBound(body);
  }
  final literals = <ValueId>{};
  final comparisons = <ValueId, CompareI64>{};
  var buffers = 0;
  for (final block in body.blocks) {
    for (final (id, op) in block.definitions) {
      if (_producesDouble(op)) return integerFrameBound(body);
      if (op is ConstI64) literals.add(id);
      if (op is CompareI64) comparisons[id] = op;
      if (op is StackArguments) buffers += op.outgoing;
      if (op is StackSpace) buffers += (op.bytes + 7) & -8;
    }
  }
  var peak = 0;
  final across = <ValueId>{};
  for (final block in body.blocks) {
    final live = <ValueId>{};
    void read(ValueId id) {
      if (literals.contains(id) || !live.add(id)) return;
      if (comparisons[id] case final comparison?) {
        read(comparison.left);
        read(comparison.right);
      }
      if (live.length > peak) peak = live.length;
    }

    if (block.end case Branch(:final condition)) read(condition);
    if (block.end case Return(:final inputs)) inputs.forEach(read);
    for (final edge in block.end.edges) {
      edge.arguments.forEach(read);
    }
    for (final (id, op) in block.definitions.reversed) {
      live.remove(id);
      operandsOf(op).forEach(read);
    }
    live.removeAll(block.parameters);
    across.addAll(live);
  }
  final bytes = (peak + across.length + 16) * 8 + buffers;
  final bound = 16 + ((bytes + 15) & -16);
  final all = integerFrameBound(body);
  return bound < all ? bound : all;
}

/// Direct and indirect calls in one frame run at different times.
int calleeFrameBound(
  LirFunction body, {
  required int Function(Declaration) direct,
  required int indirectBytes,
}) {
  var peak = 0;
  for (final block in body.blocks) {
    for (final (_, op) in block.definitions) {
      final bytes = switch (op) {
        CallDirect(:final target) => direct(target),
        CallAddress() => indirectBytes,
        _ => 0,
      };
      if (bytes > peak) peak = bytes;
    }
  }
  return peak;
}

/// Stack bounds for an acyclic group of native services. A direct call
/// outside the group enters the system. [indirectBytes] is the most any
/// indirect call can add before entering the separately counted Dart code.
Map<Declaration, int> callFrameBounds(
  Iterable<LirFunction> services, {
  required int indirectBytes,
  int Function(LirFunction) frameBytes = integerFrameBound,
}) {
  final bodies = {for (final body in services) body.declaration: body};
  final bounds = <Declaration, int>{};
  int depth(Declaration id) {
    if (bounds[id] case final bytes?) return bytes;
    final body = bodies[id];
    if (body == null) return 0;
    final peak = calleeFrameBound(
      body,
      direct: depth,
      indirectBytes: indirectBytes,
    );
    return bounds[id] = frameBytes(body) + peak;
  }

  bodies.keys.forEach(depth);
  return bounds;
}
