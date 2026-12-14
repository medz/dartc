// Writing JSON: the characters to escape are found eight bytes, or four code
// units, at a time, and the runs between them are written whole.
import 'dart:_heap/machine.dart' show classNumber;
import 'dart:_heap/objects.dart'
    show loadInt64, loadUint16, loadUint8, storeInt64, storeUint32, storeUint8;
import 'dart:_internal' show ClassID;

/// Where the next byte from [i] that a JSON string must escape is in the
/// one-byte string [s], or [end] if there is none.
int _nextEscape(String s, int i, int end) {
  for (; i + 8 <= end; i += 8) {
    final marks = _stringEnds(loadInt64(s, i));
    if (marks != 0) return i + _before(marks);
  }
  for (; i < end; i++) {
    final char = loadUint8(s, i);
    if (char == 0x22 || char == 0x5C || char < 0x20) return i;
  }
  return end;
}

/// Where the next code unit from [i] that may need escaping is in the two-byte
/// string [s]: '"', '\', a control character or a surrogate. [end] if none.
int _nextUnitEscape(String s, int i, int end) {
  for (; i + 4 <= end; i += 4) {
    final units = loadInt64(s, i * 2);
    final surrogates = (units & 0xF800F800F800F800) ^ _surrogateUnits;
    final marks =
        _unitEnds(units) | (surrogates - _unitOnes) & ~surrogates & _laneTops;
    if (marks != 0) return i + _countLanes(((marks & -marks) - 1) & _laneTops);
  }
  for (; i < end; i++) {
    final unit = loadUint16(s, i * 2);
    if (unit == 0x22 ||
        unit == 0x5C ||
        unit < 0x20 ||
        unit & 0xF800 == 0xD800) {
      return i;
    }
  }
  return end;
}

@patch
class _JsonStringifier {
  /// Finds what to escape eight bytes, or four code units, at a time and
  /// writes the runs between them whole. Only two-byte strings have
  /// surrogates.
  @patch
  void writeStringContent(String s) {
    final wide = classNumber(s) == ClassID.cidTwoByteString;
    final length = s.length;
    var offset = 0;
    var i = wide ? _nextUnitEscape(s, 0, length) : _nextEscape(s, 0, length);
    while (i < length) {
      final unit = s.codeUnitAt(i);
      final isLone = unit & 0xF800 != 0xD800
          ? true
          : unit < 0xDC00
          ? !(i + 1 < length && s.codeUnitAt(i + 1) & 0xFC00 == 0xDC00)
          : !(i > 0 && s.codeUnitAt(i - 1) & 0xFC00 == 0xD800);
      if (isLone) {
        if (i > offset) writeStringSlice(s, offset, i);
        offset = i + 1;
        if (unit < 0xD800) {
          _writeEscape(unit);
        } else {
          writeCharCode(_JsonStringifier.backslash);
          writeCharCode(_JsonStringifier.char_u);
          writeCharCode(_JsonStringifier.char_d);
          writeCharCode(_JsonStringifier.hexDigit((unit >> 8) & 0xf));
          writeCharCode(_JsonStringifier.hexDigit((unit >> 4) & 0xf));
          writeCharCode(_JsonStringifier.hexDigit(unit & 0xf));
        }
      }
      i = wide
          ? _nextUnitEscape(s, i + 1, length)
          : _nextEscape(s, i + 1, length);
    }
    if (offset == 0) {
      writeString(s);
    } else if (offset < length) {
      writeStringSlice(s, offset, length);
    }
  }

  /// Writes the escape of [charCode]: '"', '\' or a control character.
  void _writeEscape(int charCode) {
    writeCharCode(_JsonStringifier.backslash);
    switch (charCode) {
      case _JsonStringifier.backspace:
        writeCharCode(_JsonStringifier.char_b);
      case _JsonStringifier.tab:
        writeCharCode(_JsonStringifier.char_t);
      case _JsonStringifier.newline:
        writeCharCode(_JsonStringifier.char_n);
      case _JsonStringifier.formFeed:
        writeCharCode(_JsonStringifier.char_f);
      case _JsonStringifier.carriageReturn:
        writeCharCode(_JsonStringifier.char_r);
      case _JsonStringifier.quote || _JsonStringifier.backslash:
        writeCharCode(charCode);
      default:
        writeCharCode(_JsonStringifier.char_u);
        writeCharCode(_JsonStringifier.char_0);
        writeCharCode(_JsonStringifier.char_0);
        writeCharCode(_JsonStringifier.hexDigit((charCode >> 4) & 0xf));
        writeCharCode(_JsonStringifier.hexDigit(charCode & 0xf));
    }
  }
}

@patch
class _JsonUtf8Stringifier {
  /// Numbers are ASCII one-byte strings, which take the fast path.
  @patch
  void writeAsciiString(String string) {
    writeStringSlice(string, 0, string.length);
  }

  /// Copies ASCII runs of one-byte strings into the buffer eight bytes at a
  /// time. The buffer fills and flushes where it did.
  @patch
  void writeStringSlice(String string, int start, int end) {
    if (classNumber(string) == ClassID.cidTwoByteString) {
      _writeTwoByteSlice(string, start, end);
      return;
    }
    var i = start;
    while (i < end) {
      var j = index;
      if (j == buffer.length) {
        addChunk(buffer, 0, j);
        buffer = Uint8List(bufferSize);
        j = index = 0;
      }
      final out = buffer;
      final stop = end - i < out.length - j ? end : i + out.length - j;
      for (; i + 8 <= stop; i += 8, j += 8) {
        final word = loadInt64(string, i);
        if (word & _notAscii != 0) break;
        storeInt64(out, j, word);
      }
      for (; i < stop; i++, j++) {
        final char = loadUint8(string, i);
        if (char >= 0x80) break;
        storeUint8(out, j, char);
      }
      index = j;
      if (i < stop) writeMultiByteCharCode(loadUint8(string, i++));
    }
  }

  /// [writeStringSlice] for two-byte strings: ASCII runs four code units at a
  /// time, narrowed to bytes.
  void _writeTwoByteSlice(String string, int start, int end) {
    var i = start;
    while (i < end) {
      var j = index;
      if (j == buffer.length) {
        addChunk(buffer, 0, j);
        buffer = Uint8List(bufferSize);
        j = index = 0;
      }
      final out = buffer;
      final stop = end - i < out.length - j ? end : i + out.length - j;
      for (; i + 4 <= stop; i += 4, j += 4) {
        final units = loadInt64(string, i * 2);
        if (units & _notAsciiUnits != 0) break;
        final low = units & 0xFF | units >>> 8 & 0xFF00;
        final high = units >>> 16 & 0xFF0000 | units >>> 24 & 0xFF000000;
        storeUint32(out, j, low | high);
      }
      for (; i < stop; i++, j++) {
        final unit = loadUint16(string, i * 2);
        if (unit >= 0x80) break;
        storeUint8(out, j, unit);
      }
      index = j;
      if (i == stop) continue;
      final char = loadUint16(string, i++ * 2);
      if (char & 0xF800 != 0xD800) {
        writeMultiByteCharCode(char);
      } else if (char < 0xDC00 &&
          i < end &&
          loadUint16(string, i * 2) & 0xFC00 == 0xDC00) {
        final next = loadUint16(string, i++ * 2);
        writeFourByteCharCode(
          0x10000 + ((char & 0x3ff) << 10) + (next & 0x3ff),
        );
      } else {
        writeMultiByteCharCode(unicodeReplacementCharacterRune);
      }
    }
  }
}
