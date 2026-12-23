part of '../dartc_x86_64.dart';

final class _Branch(final int start, final int opcode, final CodeLabel label) {
  bool get call => opcode == 0xe8;
  int get growth => opcode == 0xeb ? 3 : 4;
  int get end => start + (call ? 5 : 2);
}

/// Only widened jumps change the layout. Calls always take five bytes.
final class _Layout(List<_Branch> branches) {
  final _changes = <(int, int)>[];
  int get growth => _changes.isEmpty ? 0 : _changes.last.$2;

  this {
    final distances = List<int>.filled(branches.length, 0);
    final pending = <int>[];
    void move(int i, int delta) {
      if (branches[i].call || distances[i].bitLength >= 8) return;
      distances[i] += delta;
      if (distances[i].bitLength >= 8) pending.add(i);
    }

    for (final (i, b) in branches.indexed) {
      move(i, b.label.offset - b.end);
    }
    // Widening a jump can only increase the span of a jump that crosses
    // it. Each widens once, and only nearby short jumps can still cross it.
    while (pending.isNotEmpty) {
      final i = pending.removeLast(), jump = branches[i];
      for (var j = i - 1; j >= 0; j--) {
        final b = branches[j];
        if (jump.start - b.end > 127) break;
        if (b.label.offset > jump.start) move(j, jump.growth);
      }
      for (var j = i + 1; j < branches.length; j++) {
        final b = branches[j];
        if (b.start - jump.start > 126) break;
        if (b.label.offset <= jump.start) move(j, -jump.growth);
      }
    }
    for (final (i, b) in branches.indexed) {
      if (distances[i].bitLength >= 8) {
        _changes.add((b.start, growth + b.growth));
      }
    }
  }

  /// A jump's own growth first counts at the instruction after it.
  int offset(int pc) {
    var low = 0, high = _changes.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (_changes[mid].$1 < pc) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low == 0 ? pc : pc + _changes[low - 1].$2;
  }

  Uint8List encode(CodePages bytes, List<_Branch> branches) {
    final result = Uint8List(bytes.length + growth);
    final data = ByteData.sublistView(result);
    var from = 0, to = 0, change = 0;
    for (final b in branches) {
      final start = to + b.start - from;
      bytes.copy(result, to, start, from);
      from = b.end;
      to = start;
      final wide = change < _changes.length && _changes[change].$1 == b.start;
      if (wide) {
        change++;
        if (b.opcode == 0xeb) {
          result[to++] = 0xe9;
        } else {
          result[to++] = 0x0f;
          result[to++] = b.opcode + 0x10;
        }
      } else {
        result[to++] = b.opcode;
      }
      final width = wide || b.call ? 4 : 1;
      final distance = offset(b.label.offset) - (to + width);
      if (distance.bitLength >= width * 8) throw RangeError.value(distance);
      if (width == 1) {
        data.setInt8(to, distance);
      } else {
        data.setInt32(to, distance, .little);
      }
      to += width;
    }
    bytes.copy(result, to, result.length, from);
    return result;
  }
}

/// A block reached only by the true edge of a word test can use that
/// SSA value directly. An entry, a second incoming edge (even one from
/// the same branch) or a test of another word gives no such fact.
Set<ValueId> _guardedScans(LirFunction function) {
  final tests = <BlockId, ValueId?>{function.blocks.first.id: null};
  for (final block in function.blocks) {
    final end = block.end;
    for (final edge in end.edges) {
      final next = edge.block;
      tests[next] =
          !tests.containsKey(next) && end is Branch && end.yes.block == next
          ? end.condition
          : null;
    }
  }
  return {
    for (final block in function.blocks)
      if (tests[block.id] case final tested?)
        for (final (id, op) in block.definitions)
          if (op is CountZerosI64 && op.value == tested) id,
  };
}

extension on _Emitter {
  Fragment _finish(String symbol) {
    final length = a.offset;
    for (final (label, edge) in _landings) {
      a.bind(label);
      _regainStack();
      _moveAll(alloc.edgeMoves(edge));
      a.jump(labels[edge.block]!);
    }
    final Assembly(:text, :finalOffset) = a.finish();
    int moved(int offset) => finalOffset?.call(offset) ?? offset;
    int at(int position) => moved(
      position < blocks.length ? labels[blocks[position].id]!.offset : length,
    );

    // A function without a loop or a frame is part of whichever loop
    // calls it.
    final loops = innerLoops(blocks).toList();
    if (loops.isEmpty && !framed) loops.add((0, blocks.length - 1));
    return Fragment.assembled(
      symbol,
      text,
      loops: [
        for (final (first, last) in loops)
          if ((start: at(first), end: at(last + 1)) case final span
              when span.end - span.start <= codeLine)
            span,
      ],
      exit: alloc.needsFrame ? alloc.frameExit(distance: 8) : null,
      handlers: [
        for (final (returned, label) in _handlers.finish())
          (
            returned: moved(returned),
            handler: label == null ? null : moved(label.offset),
          ),
      ],
      frames: abi._framesOf(text, _steps),
    );
  }
}

extension on _Emitter {
  /// Whether this compared a zero extended word in memory, such as a class
  /// tag, with a constant for the branch.
  bool _tagTest(
    ValueId id,
    AccessWidth width,
    Memory source,
    ValueId condition,
    List<(ValueId, WordOp)> ops,
    int i,
  ) {
    if (alloc.comparisons[condition] case EqualI64(:final left, :final right)
        when width == .word32 &&
            (left == id || right == id) &&
            ops.last.$1 == condition &&
            ops
                .skip(i + 1)
                .take(ops.length - i - 2)
                .every((d) => d.$2 is ConstI64)) {
      final bits = alloc.constants[left == id ? right : left];
      if (bits == null || bits < 0 || bits > 0x7fffffff) return false;
      a._compareToWord(source, bits);
      return true;
    }
    return false;
  }

  /// Adds one to a word where a condition the carry can hold is met, or
  /// where it is not. No other operation reads the sum.
  bool _countIf(int d, ValueId sum, AddI64 add, SelectI64 choice) {
    final SelectI64(:condition, :ifTrue, :ifFalse) = choice;
    final word = add.left;
    if (_immediate(add.right) != 1 ||
        d >= _xmm ||
        (ifTrue, ifFalse) != (sum, word) && (ifTrue, ifFalse) != (word, sum)) {
      return false;
    }
    final bool carries;
    switch (alloc.comparisons[condition]) {
      case EqualI64(:final left, :final right) when _immediate(right) == 0:
        a.binaryImmediate(.cmp, _read(left, _tmp), 1);
        carries = true;
      case null:
        a.binaryImmediate(.cmp, _read(condition, _tmp), 1);
        carries = false;
      default:
        return false;
    }
    _into(d, word);
    carries == (ifTrue == sum)
        ? a.binaryImmediate(.adc, d, 0)
        : a.binaryImmediate(.sbb, d, -1);
    return true;
  }
}
