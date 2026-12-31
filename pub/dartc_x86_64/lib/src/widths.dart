part of '../dartc_x86_64.dart';

/// The words of [function] whose high half is zero. An instruction on 32 bits
/// clears that half, so it gives such a word as well as one on 64 bits does,
/// and is a byte shorter if it names none of the registers from R8 on.
ValueSet _narrowWords(LirFunction function, ValueTable<int> constants) {
  // The number of low bits that a value can use. It only grows from zero, and
  // that of a parameter in few steps, so that a loop which counts settles.
  final widths = Uint8List(function.valueLimit);
  for (final p in function.parameters) {
    widths[p.index] = 64;
  }
  int width(ValueId v) => switch (constants[v]) {
    final bits? => _widthOf(bits),
    null => widths[v.index],
  };
  final blocks = function.blockTable;
  var grown = true;
  void grow(ValueId v, int bits) {
    if (bits <= widths[v.index]) return;
    widths[v.index] = bits;
    grown = true;
  }

  while (grown) {
    grown = false;
    for (final block in function.blocks) {
      for (final (id, op) in block.definitions) {
        grow(id, _resultWidth(op, width, constants));
      }
      for (final Edge(block: target, :arguments) in block.end.edges) {
        final parameters = blocks[target]!.parameters;
        for (final (i, v) in arguments.indexed) {
          final bits = width(v);
          grow(parameters[i], _growth.firstWhere((step) => bits <= step));
        }
      }
    }
  }
  return ValueSet(function.valueLimit)..addAll([
    for (var i = 0; i < widths.length; i++)
      if (widths[i] > 0 && widths[i] <= 32) ValueId(i),
    for (final block in function.blocks)
      for (final (_, op) in block.definitions)
        if (op case UnsignedLessI64(:final left, :final right)
            when _staysOutside(function, constants, width, left, right))
          left,
  ]);
}

/// Whether only a test that it is below [limit] reads [word], which is as far
/// above the start of a range as a word of 32 bits is. One in front of the
/// range is no less out of it if the sum wraps at 32 bits.
bool _staysOutside(
  LirFunction function,
  ValueTable<int> constants,
  int Function(ValueId) width,
  ValueId word,
  ValueId limit,
) {
  if (function.operations[word] case AddI64(:final left, :final right)) {
    final from = -(constants[right] ?? 0), count = constants[limit] ?? 0;
    return from > 0 &&
        count > 0 &&
        from <= (1 << 32) - count &&
        width(left) <= 32 &&
        function.usesOf(word) == 1;
  }
  return false;
}

const _growth = [0, 1, 8, 16, 32, 64];

int _widthOf(int bits) => bits < 0 ? 64 : bits.bitLength;

int _resultWidth(
  WordOp op,
  int Function(ValueId) width,
  ValueTable<int> constants,
) {
  int larger(ValueId a, ValueId b) => max(width(a), width(b));
  final bits = switch (op) {
    ConstI64(:final bits) => _widthOf(bits),
    LoadWord(width: .byte) => 8,
    LoadWord(width: .half) => 16,
    LoadWord(width: .word32) || LoadAcquire32() || RotateRightI32() => 32,
    Comparison() => 1,
    PopulationI64() || CountZerosI64() => 7,
    SwapBytesI64(:final width) => 8 * width.bytes,
    CopyI64(:final value) => width(value),
    ZeroExtendI32(:final value) => min(width(value), 32),
    SignExtendI32(:final value) when width(value) < 32 => width(value),
    ShiftRightI64(:final value, :final bits, :final signed)
        when !signed || width(value) < 64 =>
      max(width(value) - bits, 0),
    ShiftRightByI64(:final left, :final signed)
        when !signed || width(left) < 64 =>
      width(left),
    ShiftLeftI64(:final left, :final right) => switch (constants[right]) {
      final count? => width(left) + (count & 63),
      null => 64,
    },
    AndI64(:final left, :final right) => min(width(left), width(right)),
    OrI64(:final left, :final right) ||
    XorI64(:final left, :final right) => larger(left, right),
    AddI64(:final left, :final right) => larger(left, right) + 1,
    MulI64(:final left, :final right) => width(left) + width(right),
    UnsignedDivideI64(:final left) => width(left),
    SelectI64(:final ifTrue, :final ifFalse) => larger(ifTrue, ifFalse),
    _ => 64,
  };
  return min(bits, 64);
}
