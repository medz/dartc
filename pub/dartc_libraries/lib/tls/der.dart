part of 'tls.dart';

/// A value in the encoding rules of X.690: a tag, a length, and then the
/// contents, which can be values again.
final class _Der._(
  final Uint8List _bytes,
  final int tag,
  final int _start,

  /// The places of the contents, of their end, and of the next value.
  final int _contents,
  final int _end,
  final int _next,
) {
  factory(Uint8List bytes) => _Der._at(bytes, 0, bytes.length);

  factory _at(Uint8List bytes, int start, int limit) {
    int next(int at) => at < limit ? bytes[at] : throw _wrong;
    var at = start + 2;
    var length = next(start + 1);
    if (length == 0x80) {
      // Files of some programs only mark the end, by two zeros.
      while (next(at) != 0) {
        at = _Der._at(bytes, at, limit)._next;
      }
      next(at + 1);
      return ._(bytes, bytes[start], start, start + 2, at, at + 2);
    }
    if (length > 0x80) {
      final count = length & 0x7f;
      if (count > 4) throw _wrong;
      length = 0;
      for (var i = 0; i < count; i++) {
        length = length << 8 | next(at++);
      }
    }
    if (at + length > limit) throw _wrong;
    final end = at + length;
    return ._(bytes, bytes[start], start, at, end, end);
  }

  /// A value with that [tag].
  static Uint8List write(int tag, List<int> contents) {
    final length = [
      for (var shift = 24; shift >= 0; shift -= 8)
        if (contents.length >> shift != 0) contents.length >> shift & 255,
    ];
    return Uint8List.fromList([
      tag,
      if (contents.length >= 0x80) 0x80 | length.length,
      if (contents.isEmpty) 0 else ...length,
      ...contents,
    ]);
  }

  static const _wrong = TlsFailure('Damaged key or certificate');

  static const integer = 2;
  static const sequence = 0x30;

  /// The contents as values.
  late final List<_Der> parts = () {
    final parts = <_Der>[];
    for (var at = _contents; at < _end; at = parts.last._next) {
      parts.add(_Der._at(_bytes, at, _end));
    }
    return parts;
  }();

  _Der operator [](int index) =>
      index < parts.length ? parts[index] : throw _wrong;

  /// The contents.
  Uint8List get contents => Uint8List.sublistView(_bytes, _contents, _end);

  /// The contents of a string of bytes, which can consist of such strings.
  Uint8List get octets {
    const isMade = 0x20;
    if (tag & isMade == 0) return contents;
    final all = BytesBuilder();
    for (final part in parts) {
      all.add(part.octets);
    }
    return all.takeBytes();
  }

  /// The value with its tag and length.
  Uint8List get whole => Uint8List.sublistView(_bytes, _start, _next);

  /// The contents of a bit string, which start with the number of bits that are
  /// left out at the end.
  Uint8List get bits => Uint8List.sublistView(contents, 1);

  int get number {
    var result = 0;
    for (final byte in contents) {
      result = result << 8 | byte;
    }
    return result;
  }

  /// The numbers of an object identifier with points between them.
  String get name {
    final numbers = <int>[];
    var number = 0;
    for (final byte in contents) {
      number = number << 7 | byte & 0x7f;
      if (byte & 0x80 != 0) continue;
      if (numbers.isEmpty) {
        final first = number < 80 ? number ~/ 40 : 2;
        numbers
          ..add(first)
          ..add(number - 40 * first);
      } else {
        numbers.add(number);
      }
      number = 0;
    }
    return numbers.join('.');
  }

  String get text {
    const wide = 30;
    if (tag != wide) return utf8.decode(contents, allowMalformed: true);
    return String.fromCharCodes([
      for (var i = 0; i + 1 < contents.length; i += 2)
        contents[i] << 8 | contents[i + 1],
    ]);
  }

  DateTime get time {
    const short = 23;
    // Years with two digits are those from 1950 to 2049.
    var digits = text.replaceAll('Z', '');
    if (tag == short) {
      digits = (digits.compareTo('5') >= 0 ? '19' : '20') + digits;
    }
    int part(int start, int end) =>
        int.tryParse(digits.padRight(14, '0').substring(start, end)) ??
        (throw _wrong);
    return DateTime.utc(
      part(0, 4),
      part(4, 6),
      part(6, 8),
      part(8, 10),
      part(10, 12),
      part(12, 14),
    );
  }
}

/// A part of a file of PEM.
/// [RFC 7468](https://www.rfc-editor.org/rfc/rfc7468)
final class const PemPart(
  /// The kind, like `CERTIFICATE`.
  final String label,

  /// The lines before the data.
  final Map<String, String> headers,
  final Uint8List data,

  /// All of the text.
  final String text,
) {
  /// What is around each label.
  static const _dashes = '-----';
  static const _begin = '${_dashes}BEGIN ';

  /// The parts of [text], which are none if it is something else.
  static List<PemPart> parse(String text) => [
    for (final part in text.split(_begin).skip(1))
      if (part.split(_dashes) case [final label, final body, final end, _, ...]
          when end.startsWith('END '))
        ._read(label, body, '$_begin$label$_dashes$body$_dashes$end$_dashes'),
  ];

  factory _read(String label, String body, String text) {
    final headers = <String, String>{};
    final data = StringBuffer();
    for (final line in const LineSplitter().convert(body)) {
      final separator = line.indexOf(':');
      if (separator < 0) {
        data.write(line.trim());
      } else {
        headers[line.substring(0, separator)] = line
            .substring(separator + 1)
            .trim();
      }
    }
    try {
      return PemPart(label, headers, base64.decode('$data'), text);
    } on FormatException {
      throw _Der._wrong;
    }
  }

  bool get isEncrypted =>
      label.startsWith('ENCRYPTED') || headers.containsKey('DEK-Info');
}
