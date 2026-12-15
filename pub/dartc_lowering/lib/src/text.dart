part of '../dartc_lowering.dart';

extension on IntegerText {
  int get maximum => literals.fold(
    maxDecimalBytes * values.length,
    (n, s) => n + utf8.encode(s).length,
  );
}

extension on _Lowering {
  // Inputs have already been evaluated from left to right. Place the
  // results backwards so each conversion can end at the previous start.
  WordOp _integerText(IntegerText op) {
    ValueId offset(ValueId p, int n) => _add(AddI64(p, _add(ConstI64(n))));
    final size = 8 + op.maximum;
    final end = offset(_add(StackSpace(size)), size);
    var start = end;
    for (var i = op.values.length; i >= 0; i--) {
      final text = op.literals[i];
      if (text.isNotEmpty) {
        final bytes = utf8.encode(text);
        start = offset(start, -bytes.length);
        _literalBytes(start, bytes);
      }
      if (i == 0) break;
      // Each temporary length word is free space for the next prefix.
      final buffer = offset(start, -decimalBufferBytes);
      final view = _add(CallDirect(decimalText, [op.values[i - 1], buffer]));
      start = offset(view, 8);
    }
    final header = offset(start, -8);
    _add(StoreWord(header, _add(SubI64(end, start)), .word));
    return CopyI64(header);
  }

  void _literalBytes(ValueId p, List<int> bytes) {
    var i = 0;
    for (final width in [
      AccessWidth.word,
      AccessWidth.word32,
      AccessWidth.byte,
    ]) {
      while (i + width.bytes <= bytes.length) {
        var bits = 0;
        for (var j = 0; j < width.bytes; j++) {
          bits |= bytes[i + j] << (8 * j);
        }
        _add(StoreWord(p, _add(ConstI64(bits)), width, i));
        i += width.bytes;
      }
    }
  }
}

/// A private decimal view can be formatted in the writer's frame.
/// Keep the original program if it needs either service for anything else.
Map<Declaration, MirFunction> decimalOutputs(Iterable<MirFunction> bodies) {
  final output = <Declaration, MirFunction>{};
  for (final body in bodies) {
    final digits = <ValueId, ValueId>{};
    var writes = false;
    for (final b in body.blocks) {
      for (final (id, op) in b.definitions) {
        if (op is IntegerText) return const {};
        if (op is IntToString) digits[id] = op.value;
        if (op case StaticCall(target: consoleLine)) writes = true;
        if (op case FunctionReference(target: consoleLine)) return const {};
      }
    }
    if (!writes && digits.isEmpty) continue;
    if (!writes || digits.isEmpty) return const {};
    final remaining = digits.keys.toSet();
    final blocks = <BasicBlock<MirOp>>[];
    for (final b in body.blocks) {
      final defs = <(ValueId, MirOp)>[];
      for (final (id, op) in b.definitions) {
        if (op case StaticCall(target: consoleLine, :final arguments)) {
          final text = arguments.single;
          if (!remaining.remove(text)) return const {};
          defs.add((id, StaticCall(decimalLine, [digits[text]!])));
        } else {
          if (mirInputs(op).any(digits.containsKey)) return const {};
          if (op is! IntToString) defs.add((id, op));
        }
      }
      if (b.end case Return(:final value) when digits.containsKey(value)) {
        return const {};
      }
      if (b.end case Branch(:final condition)
          when digits.containsKey(condition)) {
        return const {};
      }
      for (final edge in b.end.edges) {
        // A loop might execute the writer more often than the conversion.
        if (edge.block.index <= b.id.index ||
            edge.arguments.any(digits.containsKey)) {
          return const {};
        }
      }
      blocks.add(BasicBlock(b.id, b.parameters, defs, b.end, cold: b.cold));
    }
    if (remaining.isNotEmpty) return const {};
    output[body.declaration] = body.withBlocks(blocks);
  }
  return output;
}
