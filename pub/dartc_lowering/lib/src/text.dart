part of '../dartc_lowering.dart';

/// Bytes needed by this UTF-8 view, including its length word.
int textFrameBytes(IntegerText text) => 8 + text.maximum;

extension on IntegerText {
  int get maximum => literals.fold(
    maxDecimalBytes * values.length,
    (n, s) => n + utf8.encode(s).length,
  );
}

extension on _Lowering {
  WordOp? _text(ValueId id, TextOp op) => switch (op) {
    StringLiteral(:final text) => _stringAddress(text),
    IntegerText() => _integerText(op),
    IntToString(:final value) => CallDirect(decimalText, [
      value,
      _add(StackSpace(decimalBufferBytes)),
    ]),
    StringLength(:final value, :final wideTag) => _stringLength(value, wideTag),
    StringUnit() => _stringUnit(id, op),
    JoinStrings() => _join(id, op),
    WriteString() => _writeString(id, op),
    ListLength(:final list) =>
      argumentVector ? LoadWord(list, .word) : CopyI64(list),
    ArgumentAt(:final list, :final index) => _argument(list, index),
  };

  Null _writeString(ValueId id, WriteString op) {
    final bytes = _add(
      CallDirect(
        stringUtf8,
        [op.value],
        signature: stringSignatures[stringUtf8]!,
        collects: true,
      ),
    );
    final view = _offset(bytes, heapFormat.count);
    _definitions.add((id, CallDirect(op.target, [view])));
    _add(RetainReference(bytes));
  }

  // Inputs have already been evaluated from left to right. Place the
  // results backwards so each conversion can end at the previous start.
  WordOp _integerText(IntegerText op) {
    final size = textFrameBytes(op);
    final end = _offset(_add(StackSpace(size)), size);
    var start = end;
    for (var i = op.values.length; i >= 0; i--) {
      final text = op.literals[i];
      if (text.isNotEmpty) {
        final bytes = utf8.encode(text);
        start = _offset(start, -bytes.length);
        _literalBytes(start, bytes);
      }
      if (i == 0) break;
      // Each temporary length word is free space for the next prefix.
      final buffer = _offset(start, -decimalBufferBytes);
      final view = _add(CallDirect(decimalText, [op.values[i - 1], buffer]));
      start = _offset(view, 8);
    }
    final header = _offset(start, -8);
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
        _add(StoreWord(p, _number(bits), width, i));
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
    final digits = <ValueId, ValueId>{}, homes = <ValueId, BlockId>{};
    var writes = false, apart = false, repeats = false;
    for (final b in body.blocks) {
      for (final (id, op) in b.definitions) {
        if (op is IntToString) {
          digits[id] = op.value;
          homes[id] = b.id;
        }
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
          apart |= homes[text] != b.id;
          defs.add((id, StaticCall(decimalLine, [digits[text]!])));
        } else {
          if (op.inputs.any(digits.containsKey)) return const {};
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
        if (edge.arguments.any(digits.containsKey)) return const {};
        repeats |= edge.block.index <= b.id.index;
      }
      blocks.add(BasicBlock(b.id, b.parameters, defs, b.end, cold: b.cold));
    }
    // A loop might execute a writer more often than its conversion.
    if (remaining.isNotEmpty || apart && repeats) return const {};
    output[body.declaration] = body.withBlocks(blocks);
  }
  return output;
}

/// Replace a final decimal write by its value through a private acyclic
/// chain. The only other exit is an uncaught command error. The owner
/// can use a negative status for failure because every line is unsigned.
Map<Declaration, MirFunction>? decimalProducers(
  CallInputs inputs,
  MirFunction owner,
  Declaration first,
) {
  final seen = {owner.declaration};
  final chain = <MirFunction>[];
  var target = first;
  while (target != decimalLine) {
    final body = inputs[target];
    if (body == null || !seen.add(target)) return null;
    chain.add(body);
    final next = body.callees
        .where((d) => d != commandError && d != parseArgument)
        .singleOrNull;
    if (next == null) return null;
    target = next;
  }
  // Adding a terminal query only pays for itself when the owner can
  // also replace the separate exit service on a command error.
  if (seen.length != inputs.bodies.length ||
      !chain.any((f) => f.callees.contains(commandError)) ||
      !_unsignedLines(inputs)) {
    return null;
  }
  final producers = <Declaration, MirFunction>{};
  final projections = {decimalLine: 0};
  for (final body in chain.reversed) {
    final f = _producer(body, projections);
    if (f == null) return null;
    final exits = {
      for (final b in f.blocks)
        if (b.end case Return(:final value)) value,
    };
    if (exits.singleOrNull case final value?
        when f.parameters.contains(value) &&
            f.blocks.every(
              (b) => b.definitions.every(
                (d) => d.$2 is NullLiteral || d.$2 is IntLiteral,
              ),
            )) {
      projections[f.declaration] = f.parameters.indexOf(value);
    } else {
      producers[f.declaration] = f;
    }
  }
  if (!producers.containsKey(first)) return null;
  return producers;
}

/// Follow the value of each output back to an unsigned literal or a mask.
/// Every producer path is forward and the call chain ends at the writer.
bool _unsignedLines(CallInputs inputs) {
  final sources = inputs._incoming;
  final pending = <_Input>[], masks = <_Input, IntAnd>{};
  for (final body in inputs.bodies) {
    for (final block in body.blocks) {
      for (final (id, op) in block.definitions) {
        if (op is IntAnd) masks[(body.declaration, id)] = op;
        if (op case StaticCall(target: decimalLine, :final arguments)) {
          pending.add((body.declaration, arguments.single));
        }
      }
    }
  }
  bool fits(_Input key) => switch (inputs._literals[key]) {
    final n? => n >= 0 && n <= 0xffffffff,
    _ => false,
  };
  final seen = <_Input>{};
  var bounded = false;
  while (pending.isNotEmpty) {
    final key = pending.removeLast();
    if (!seen.add(key)) continue;
    if (sources[key] case final next?) {
      pending.addAll(next);
      continue;
    }
    final mask = masks[key];
    if (mask == null
        ? !fits(key)
        : !fits((key.$1, mask.left)) && !fits((key.$1, mask.right))) {
      return false;
    }
    bounded = true;
  }
  return bounded;
}

/// Acyclic private calls can only inspect immutable inputs or their own
/// temporaries. A command error precedes the only possible output, so it
/// either happens on the first invocation or can never happen.
MirFunction? _producer(MirFunction f, Map<Declaration, int> projections) {
  final sig = f.signature;
  if (sig.carriesRecords ||
      sig.returnsReference ||
      sig.returnsDouble ||
      sig.doubles.isNotEmpty) {
    return null;
  }
  final blocks = <BasicBlock<MirOp>>[];
  final reached = {f.blocks.first.id};
  final tails = <BlockId>{};
  for (final b in f.blocks.reversed) {
    if (b.definitions.every((d) => d.$2 is NullLiteral) &&
        (b.end is Return ||
            b.end is Jump && tails.contains((b.end as Jump).edge.block))) {
      tails.add(b.id);
    }
  }
  var produced = false;
  for (final b in f.blocks) {
    if (!reached.contains(b.id)) continue;
    if (b.end.edges.any((e) => e.block.index <= b.id.index)) return null;
    final defs = <(ValueId, MirOp)>[];
    ValueId? result;
    for (final (id, op) in b.definitions) {
      if (result != null) {
        if (op is! NullLiteral) return null;
        continue;
      }
      switch (op) {
        case StaticCall(:final target) when target != parseArgument:
          result = id;
          if (target != commandError) {
            if (produced) return null;
            produced = true;
            if (projections[target] case final parameter?) {
              result = op.arguments[parameter];
              continue;
            }
          }
        case BinaryWord() ||
            IntLiteral() ||
            NullLiteral() ||
            StringLiteral() ||
            ListLength() ||
            ArgumentAt() ||
            NewCells() ||
            ReadCell() ||
            StaticCall(target: parseArgument):
          break;
        default:
          return null;
      }
      defs.add((id, op));
    }
    if (result == null) {
      if (b.end is Return) return null;
      reached.addAll(b.end.edges.map((e) => e.block));
    } else if (b.end is! Return &&
        !(b.end is Jump && tails.contains((b.end as Jump).edge.block))) {
      return null;
    }
    blocks.add(
      BasicBlock(
        b.id,
        b.parameters,
        defs,
        result == null ? b.end : Return(result),
        cold: b.cold,
      ),
    );
  }
  return produced && reached.length == blocks.length
      ? f.withBlocks(blocks)
      : null;
}
