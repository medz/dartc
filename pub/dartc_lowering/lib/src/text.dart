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
