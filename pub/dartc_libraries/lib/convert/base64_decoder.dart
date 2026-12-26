part of 'convert.dart';

/// Decodes base64 in either alphabet, with padding.
final class const Base64Decoder() extends Converter<String, List<int>> {
  /// The six bits of each character and [_none] for the others.
  static final _sextets = _table();
  static const _none = 0x80;

  static Bytes _table() {
    final table = Bytes(256)..fill(0, 256, _none);
    const characters =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    for (var i = 0; i < 64; i++) {
      table.set8(characters.codeUnitAt(i), i);
    }
    return table
      ..set8(0x2d, 62)
      ..set8(0x5f, 63);
  }

  @override
  Uint8List convert(String input, [int start = 0, int? end]) {
    final last = RangeError.checkValidRange(start, end, input.length);
    if ((last - start) % 4 != 0) {
      throw FormatException('No whole groups of base64', input, last);
    }
    if (start == last) return Uint8List(0);
    final padding = _unitAt(input, last - 1) != 0x3d
        ? 0
        : _unitAt(input, last - 2) != 0x3d
        ? 1
        : 2;
    final result = unsetBytes((last - start) ~/ 4 * 3 - padding) as Uint8List;
    final bytes = bytesOf(result);
    final whole = padding == 0 ? last : last - 4;
    final table = _sextets;
    var written = 0, at = start;
    for (; at < whole; at += 4, written += 3) {
      final a = _unitAt(input, at), b = _unitAt(input, at + 1);
      final c = _unitAt(input, at + 2), d = _unitAt(input, at + 3);
      if ((a | b | c | d) >= 0x100) break;
      final first = table.getUint8(a), second = table.getUint8(b);
      final third = table.getUint8(c), fourth = table.getUint8(d);
      // Only [_none] has its bit, so one of the four is no sextet.
      if ((first | second | third | fourth) >= _none) break;
      final group = first << 18 | second << 12 | third << 6 | fourth;
      bytes.set8(written, group >>> 16);
      bytes.set8(written + 1, group >>> 8);
      bytes.set8(written + 2, group);
    }
    // Reading the four one by one throws at the wrong one.
    if (at < whole) _group(input, at, 4);
    if (padding > 0) {
      final group = _group(input, whole, 4 - padding);
      // A bit that no byte takes would be lost.
      if (group & 0xffff >>> 8 * (2 - padding) != 0) {
        throw FormatException('Not all bits of base64 used', input, last - 3);
      }
      bytes.set8(written, group >>> 16);
      if (padding == 1) bytes.set8(written + 1, group >>> 8);
    }
    return result;
  }

  /// The 24 bits of [count] characters from [at] on, and zeros for the rest.
  static int _group(String input, int at, int count) {
    var group = 0;
    for (var i = 0; i < count; i++) {
      final unit = _unitAt(input, at + i);
      if (!_sextets.isSextet(unit)) {
        throw FormatException('Not base64', input, at + i);
      }
      group |= _sextets.getUint8(unit) << 18 - 6 * i;
    }
    return group;
  }

  @override
  StringConversionSink startChunkedConversion(Sink<List<int>> sink) =>
      _Base64DecoderSink(sink);
}

extension on Bytes {
  /// Whether [unit] stands for six bits in this table of the decoder.
  bool isSextet(int unit) =>
      unit < 0x100 && getUint8(unit) != Base64Decoder._none;
}

/// Keeps the characters at the end of a piece that make no four for the next
/// one.
final class _Base64DecoderSink(final Sink<List<int>> _sink)
    extends StringConversionSink {
  String _kept = '';

  /// Whether the padding was there, so that nothing can follow.
  bool _isPadded = false;

  @override
  void addSlice(String chunk, int start, int end, bool isLast) {
    RangeError.checkValidRange(start, end, chunk.length);
    if (_isPadded && start < end) {
      throw FormatException('More base64 after the padding', chunk, start);
    }
    if (_kept.isNotEmpty) {
      chunk = _kept + chunk.substring(start, end);
      start = 0;
      end = chunk.length;
    }
    final last = end - (end - start) % 4;
    _kept = chunk.substring(last, end);
    if (last > start) {
      _isPadded = _unitAt(chunk, last - 1) == 0x3d;
      if (_isPadded && last < end) {
        throw FormatException('More base64 after the padding', chunk, last);
      }
      _sink.add(const Base64Decoder().convert(chunk, start, last));
    }
    if (isLast) close();
  }

  @override
  void close() {
    if (_kept.isNotEmpty) {
      throw FormatException('No whole groups of base64', _kept, _kept.length);
    }
    _sink.close();
  }
}
