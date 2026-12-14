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
int integerFrameBound(LirFunction function) {
  var bytes = 8 * function.valueLimit;
  var captures = false;
  for (final block in function.blocks) {
    for (final (_, op) in block.definitions) {
      if (op is StackSpace) bytes += (op.bytes + 7) & -8;
      if (op is CallDirect && (op.capture?.isNotEmpty ?? true)) captures = true;
    }
  }
  // Captured words can be live in the caller alone. The map has
  // sixteen save codes, one per preserved word register.
  if (captures) bytes += 16 * 8;
  return 16 + ((bytes + 15) & -16);
}

bool _producesDouble(WordOp op) =>
    op is SqrtF64 ||
    op is SignedI64ToF64 ||
    (op is CallDirect && op.signature.returnsDouble);

/// A tighter bound for word-only functions with many blocks.
/// Only values read outside their defining block can span a block
/// boundary. The scan reuses a spill slot unless all slots are live at
/// once. Count those values, every value of the largest block and the
/// entire preserved bank, including any words captured for a stack walk.
int wordServiceFrameBound(LirFunction body) {
  if (body.signature.doubles.isNotEmpty || body.signature.returnsDouble) {
    return integerFrameBound(body);
  }
  final across = <ValueId>{};
  var largest = 0, buffers = 0;
  for (final block in body.blocks) {
    final local = {
      ...block.parameters,
      for (final d in block.definitions) d.$1,
    };
    if (local.length > largest) largest = local.length;
    void read(ValueId id) {
      if (!local.contains(id)) across.add(id);
    }

    for (final (_, op) in block.definitions) {
      if (_producesDouble(op)) return integerFrameBound(body);
      if (op is StackSpace) buffers += (op.bytes + 7) & -8;
      operandsOf(op).forEach(read);
    }
    if (block.end case Branch(:final condition)) read(condition);
    if (block.end case Return(:final value)) read(value);
    for (final edge in block.end.edges) {
      edge.arguments.forEach(read);
    }
  }
  final bytes = (largest + across.length + 16) * 8 + buffers;
  final bound = 16 + ((bytes + 15) & -16);
  final all = integerFrameBound(body);
  return bound < all ? bound : all;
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
  int depth(LirFunction body) {
    if (bounds[body.declaration] case final bytes?) return bytes;
    var peak = 0;
    for (final block in body.blocks) {
      for (final (_, op) in block.definitions) {
        final nested = switch (op) {
          CallDirect(:final target) when bodies.containsKey(target) => depth(
            bodies[target]!,
          ),
          CallAddress() => indirectBytes,
          _ => 0,
        };
        if (nested > peak) peak = nested;
      }
    }
    return bounds[body.declaration] = frameBytes(body) + peak;
  }

  bodies.values.forEach(depth);
  return bounds;
}
