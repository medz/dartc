part of 'convert.dart';

/// RFC 4648 with `+` and `/`, or with `-` and `_`. Both decode either.
const Base64Codec base64 = Base64Codec();
const Base64Codec base64Url = Base64Codec.urlSafe();

String base64Encode(List<int> bytes) => base64.encode(bytes);

String base64UrlEncode(List<int> bytes) => base64Url.encode(bytes);

Uint8List base64Decode(String source) => base64.decode(source);

/// Encodes three bytes as four characters, and fills up the last four with `=`.
final class const Base64Codec._(final Base64Encoder _encoder)
    extends Codec<List<int>, String> {
  const new() : this._(const Base64Encoder());
  const new urlSafe() : this._(const Base64Encoder.urlSafe());

  @override
  Base64Encoder get encoder => _encoder;

  @override
  Base64Decoder get decoder => const Base64Decoder();

  @override
  Uint8List decode(String encoded) => decoder.convert(encoded);

  /// [source] with the bytes from [start] to [end] in the first alphabet, with
  /// padding and without `%`-escapes. Throws a [FormatException] if that part
  /// encodes no bytes.
  String normalize(String source, [int start = 0, int? end]) {
    final last = RangeError.checkValidRange(start, end, source.length);
    final sextets = Base64Decoder._sextets;
    StringBuffer? result;
    // The characters before [stop] are copied in runs, each of which ends at
    // one that is written another way.
    var run = 0, count = 0, padding = 0, stop = last;
    for (var at = start; at < last;) {
      final first = _unitAt(source, at);
      if (padding == 0 &&
          sextets.isSextet(first) &&
          first != 0x2d &&
          first != 0x5f) {
        count++;
        at++;
        continue;
      }
      final escape = first == 0x25;
      final unit = escape ? _escaped(source, at, last) : first;
      final next = at + (escape ? 3 : 1);
      if (unit == 0x3d) {
        if (padding++ == 0) stop = at;
      } else if (padding > 0 || !sextets.isSextet(unit)) {
        throw FormatException('Not base64', source, at);
      } else {
        (result ??= StringBuffer())
          ..write(source.substring(run, at))
          ..writeCharCode(switch (unit) {
            0x2d => 0x2b,
            0x5f => 0x2f,
            _ => unit,
          });
        count++;
        run = next;
      }
      at = next;
    }
    final missing = -count & 3;
    if (missing == 3 || padding != 0 && padding != missing) {
      throw FormatException('Wrong length or padding of base64', source, last);
    }
    if (result == null && start + count + missing == last) return source;
    return '${result ?? ''}${source.substring(run, stop)}'
        '${'=' * missing}${source.substring(last)}';
  }

  /// The unit that the three characters at [at] stand for.
  static int _escaped(String source, int at, int end) {
    if (at + 3 <= end) {
      final high = _hexDigit(_unitAt(source, at + 1));
      final low = _hexDigit(_unitAt(source, at + 2));
      if (high >= 0 && low >= 0) return high << 4 | low;
    }
    throw FormatException('Not a percent escape', source, at);
  }
}

/// The value of a hexadecimal digit, or -1.
int _hexDigit(int unit) {
  if (unit ^ 0x30 case final digit when digit < 10) return digit;
  final letter = (unit | 0x20) - 0x61;
  return letter >= 0 && letter < 6 ? letter + 10 : -1;
}

/// Encodes bytes as base64.
final class const Base64Encoder._(final bool _urlSafe)
    extends Converter<List<int>, String> {
  const new() : this._(false);
  const new urlSafe() : this._(true);

  @override
  String convert(List<int> input) => _between(input, 0, input.length);

  String _between(List<int> input, int start, int end) {
    if (input is! Uint8List) {
      return _text(_checkedBytes(input, start, end), 0, end - start);
    }
    return _text(bytesOf(input), start, end);
  }

  static Bytes _checkedBytes(List<int> input, int start, int end) {
    final bytes = Bytes.unset(end - start);
    for (var i = start; i < end; i++) {
      final value = input[i];
      if (value & ~0xff != 0) {
        throw ArgumentError.value(input, 'input', 'No byte at $i: $value');
      }
      bytes.set8(i - start, value);
    }
    return bytes;
  }

  String _text(Bytes bytes, int at, int end) {
    if (at == end) return '';
    final text = NarrowText((end - at + 2) ~/ 3 * 4);
    var written = 0;
    // Six bytes are read as a word.
    for (; at + 8 <= end; at += 6, written += 8) {
      text.setWord(written, _characters(bytes.getInt64(at)));
    }
    for (; at < end; at += 3, written += 4) {
      final count = math.min(end - at, 3);
      var word = 0;
      for (var i = 0; i < count; i++) {
        word |= bytes.getUint8(at + i) << 8 * i;
      }
      final four = _characters(word);
      for (var i = 0; i < 4; i++) {
        text[written + i] = i <= count ? four >>> 8 * i & 0xff : 0x3d;
      }
    }
    return text.finish();
  }

  /// The eight characters for the six low bytes of [word].
  int _characters(int word) {
    // Each half of the word gets three bytes, of which each byte of the half
    // then gets six bits.
    final halves = word & 0xffffff | (word & 0xffffff000000) << 8;
    const both = 0x100000001;
    final sextets =
        halves >>> 2 & 0x3f * both |
        (halves & 0x3 * both) << 12 |
        halves >>> 4 & 0xf00 * both |
        (halves & 0xf00 * both) << 10 |
        halves >>> 6 & 0x30000 * both |
        (halves & 0x3f0000 * both) << 8;
    // The characters are not in one row. Each step moves the sextets from it on
    // by the difference between two of the rows.
    return sextets +
        0x41 * _ones +
        6 * _atLeast(sextets, 26) -
        75 * _atLeast(sextets, 52) +
        (_urlSafe
            ? 49 * _atLeast(sextets, 63) - 13 * _atLeast(sextets, 62)
            : 3 * _atLeast(sextets, 63) - 15 * _atLeast(sextets, 62));
  }

  /// One in each byte where [sextets] has at least [value].
  static int _atLeast(int sextets, int value) =>
      sextets + (0x80 - value) * _ones >>> 7 & _ones;

  @override
  ByteConversionSink startChunkedConversion(Sink<String> sink) =>
      _Base64EncoderSink(sink, this);
}

/// Keeps the bytes at the end of a piece that make no three for the next one.
final class _Base64EncoderSink(
  final Sink<String> _sink,
  final Base64Encoder _encoder,
) extends ByteConversionSink {
  var _kept = const <int>[];

  @override
  void add(List<int> chunk) => addSlice(chunk, 0, chunk.length, false);

  @override
  void addSlice(List<int> chunk, int start, int end, bool isLast) {
    RangeError.checkValidRange(start, end, chunk.length);
    if (_kept.isNotEmpty) {
      chunk = [..._kept, ...chunk.getRange(start, end)];
      start = 0;
      end = chunk.length;
    }
    final last = end - (end - start) % 3;
    _kept = chunk.sublist(last, end);
    if (last > start) _sink.add(_encoder._between(chunk, start, last));
    if (isLast) close();
  }

  @override
  void close() {
    if (_kept.isNotEmpty) _sink.add(_encoder.convert(_kept));
    _kept = const [];
    _sink.close();
  }
}
