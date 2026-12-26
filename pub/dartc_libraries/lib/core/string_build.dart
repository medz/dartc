part of 'core.dart';

/// The texts of one unit below 0x100 that a String was indexed for.
final _unitTexts = Storage<String?>(0x100);

String _textOfUnit(int unit) => unit > 0xff
    ? _newText(unit)
    : _unitTexts[unit] ??= (NarrowText(1)..[0] = unit).finish();

String _newText(int unit) => unit > 0xff
    ? (WideText(1)..[0] = unit).finish()
    : (NarrowText(1)..[0] = unit).finish();

String _textOfCode(int code) {
  RangeError.checkValueInInterval(code, 0, 0x10ffff, 'charCode');
  if (code <= 0xffff) return _newText(code);
  return (WideText(2)
        ..[0] = _highSurrogate(code)
        ..[1] = _lowSurrogate(code))
      .finish();
}

int _highSurrogate(int code) => 0xd7c0 + (code >> 10);
int _lowSurrogate(int code) => 0xdc00 | code & 0x3ff;

/// Whether [unit] starts a pair of surrogates, or ends one.
bool _isHighSurrogate(int unit) => unit & 0xfc00 == 0xd800;
bool _isLowSurrogate(int unit) => unit & 0xfc00 == 0xdc00;

int _codeOfPair(int high, int low) => (high << 10) + low - 0x35fdc00;

String _textOfCodes(Iterable<int> codes, int start, int? end) {
  RangeError.checkNotNegative(start, 'start');
  if (end != null && end < start) {
    throw RangeError.range(end, start, null, 'end');
  }
  if (codes is List<int>) {
    final last = end == null || end > codes.length ? codes.length : end;
    if (start >= last) return '';
    // Each byte is a unit below 0x100, so they move as a block.
    if (codes is Uint8List) {
      final text = NarrowText(last - start);
      return (text..copyBytes(0, bytesOf(codes), start, last - start)).finish();
    }
    if (codes is Uint16List) return _textOfUnits(codes, start, last);
    return _textOfList(codes, start, last);
  }
  final buffer = StringBuffer();
  final rest = codes.skip(start);
  for (final code in end == null ? rest : rest.take(end - start)) {
    buffer.writeCharCode(code);
  }
  return buffer.toString();
}

/// Units of two bytes move as a block too, unless each fits one byte.
String _textOfUnits(Uint16List units, int start, int end) {
  final length = end - start;
  var all = 0;
  for (var i = start; i < end; i++) {
    all |= units[i];
  }
  if (all >>> 8 == 0) {
    final text = NarrowText(length);
    for (var i = start; i < end; i++) {
      text[i - start] = units[i];
    }
    return text.finish();
  }
  final bytes = bytesOf(Uint8List.sublistView(units));
  return (WideText(length)..copyBytes(0, bytes, 2 * start, length)).finish();
}

String _textOfList(List<int> codes, int start, int end) {
  var all = 0, length = end - start;
  for (var i = start; i < end; i++) {
    final code = codes[i];
    all |= code;
    if (code > 0xffff) length++;
  }
  if (all >>> 8 == 0) {
    final text = NarrowText(length);
    for (var i = start; i < end; i++) {
      text[i - start] = codes[i];
    }
    return text.finish();
  }
  final text = WideText(length);
  var at = 0;
  for (var i = start; i < end; i++) {
    final code = codes[i];
    if (code >>> 16 == 0) {
      text[at++] = code;
    } else {
      RangeError.checkValueInInterval(code, 0, 0x10ffff, 'charCodes');
      text[at++] = _highSurrogate(code);
      text[at++] = _lowSurrogate(code);
    }
  }
  return text.finish();
}

/// Whether no unit of [text] from [start] to [end] is above 0xff.
bool _isNarrowBetween(String text, int start, int end) {
  if (isNarrow(text)) return true;
  var at = start;
  for (; at + 4 <= end; at += 4) {
    if (textWordAt(text, 2 * at) & 0xff00 * _ones16 != 0) return false;
  }
  for (; at < end; at++) {
    if (wideUnitAt(text, at) > 0xff) return false;
  }
  return true;
}

String _textBetween(String text, int start, int end) {
  final count = end - start;
  if (count == text.length) return text;
  if (count == 0) return '';
  if (isNarrow(text)) {
    return (NarrowText(count)..copyText(0, text, start, count)).finish();
  }
  if (!_isNarrowBetween(text, start, end)) {
    return (WideText(count)..copyText(0, text, start, count)).finish();
  }
  final result = NarrowText(count);
  _copyNarrow(result, 0, text, start, count);
  return result.finish();
}

/// Copies units below 0x100, whatever the width of [from] is.
void _copyNarrow(NarrowText to, int at, String from, int start, int count) {
  if (isNarrow(from)) {
    to.copyText(at, from, start, count);
  } else {
    for (var i = 0; i < count; i++) {
      to[at + i] = wideUnitAt(from, start + i);
    }
  }
}

String _joinTwo(String a, String b) {
  final m = a.length, n = b.length;
  if (m == 0) return b;
  if (n == 0) return a;
  return isNarrow(a) && isNarrow(b)
      ? (NarrowText(m + n)
              ..copyText(0, a, 0, m)
              ..copyText(m, b, 0, n))
            .finish()
      : (WideText(m + n)
              ..copyText(0, a, 0, m)
              ..copyText(m, b, 0, n))
            .finish();
}

String _repeatedText(String text, int times) {
  if (times <= 0 || text.isEmpty) return '';
  if (times == 1) return text;
  final count = text.length, length = count * times;
  if (isNarrow(text)) {
    final result = NarrowText(length);
    if (count == 1) {
      result.fill(0, length, narrowUnitAt(text, 0));
    } else {
      result.copyText(0, text, 0, count);
      for (var at = count; at < length; at *= 2) {
        result.copy(at, result, 0, at < length - at ? at : length - at);
      }
    }
    return result.finish();
  }
  final result = WideText(length)..copyText(0, text, 0, count);
  for (var at = count; at < length; at *= 2) {
    result.copy(at, result, 0, at < length - at ? at : length - at);
  }
  return result.finish();
}

String _replacedText(String text, int start, int end, String replacement) {
  final out = StringBuffer._(text.length - end + start + replacement.length)
    .._writeBetween(text, 0, start)
    .._writeBetween(replacement, 0, replacement.length)
    .._writeBetween(text, end, text.length);
  return out.toString();
}

String _replaceFirstText(String text, String from, String to, int start) {
  final at = _indexOfText(text, from, start);
  return at < 0 ? text : _replacedText(text, at, at + from.length, to);
}

String _replaceText(String text, String from, String to) {
  var match = _indexOfText(text, from, 0);
  if (match < 0) return text;
  final out = StringBuffer._(text.length);
  var written = 0;
  while (match >= 0) {
    out
      .._writeBetween(text, written, match)
      .._writeBetween(to, 0, to.length);
    written = match + from.length;
    // An empty text is found again where it was found last.
    final next = from.isEmpty ? match + 1 : written;
    match = next > text.length ? -1 : _indexOfText(text, from, next);
  }
  out._writeBetween(text, written, text.length);
  return out.toString();
}

String _replaceFirstMatch(
  String text,
  Pattern from,
  String Function(Match) replace,
  int start,
) {
  final matches = from.allMatches(text, start).iterator;
  if (!matches.moveNext()) return text;
  final match = matches.current;
  return _replacedText(text, match.start, match.end, replace(match));
}

String _replaceMatches(
  String text,
  Pattern from,
  String Function(Match) replace,
) {
  final out = StringBuffer._(text.length);
  var written = 0;
  for (final match in from.allMatches(text)) {
    final part = replace(match);
    out
      .._writeBetween(text, written, match.start)
      .._writeBetween(part, 0, part.length);
    written = match.end;
  }
  out._writeBetween(text, written, text.length);
  return out.toString();
}

String _splitMapJoin(
  String text,
  Pattern pattern,
  String Function(Match)? onMatch,
  String Function(String)? onNonMatch,
) {
  final out = StringBuffer._(text.length);
  var written = 0;
  void writeRest(int end) {
    final part = _textBetween(text, written, end);
    out.write(onNonMatch == null ? part : onNonMatch(part));
  }

  for (final match in pattern.allMatches(text)) {
    writeRest(match.start);
    out.write(onMatch == null ? match[0] : onMatch(match));
    written = match.end;
  }
  writeRest(text.length);
  return out.toString();
}

/// Splits [text] at each [separator], which is not empty.
List<String> _splitAtText(String text, String separator) {
  final parts = <String>[];
  var start = 0;
  while (true) {
    final at = _indexOfText(text, separator, start);
    if (at < 0) break;
    parts.add(_textBetween(text, start, at));
    start = at + separator.length;
  }
  return parts..add(_textBetween(text, start, text.length));
}

/// Splits [text] at each match. An empty match divides nothing at an end of
/// the text or right after another match.
List<String> _splitAtMatches(String text, Pattern pattern) {
  final parts = <String>[];
  var start = 0, hasRest = true;
  for (final match in pattern.allMatches(text)) {
    final isEmpty = match.start == match.end;
    hasRest = !isEmpty || match.end != text.length;
    if (isEmpty && match.start == start) continue;
    parts.add(_textBetween(text, start, match.start));
    start = match.end;
  }
  if (hasRest) parts.add(_textBetween(text, start, text.length));
  return parts;
}
