part of 'tls.dart';

/// A value in the encoding rules of X.690: a tag, a length, and then the
/// contents, which can be values again.
final class _Der._(
  final Uint8List _bytes,
  final int tag,

  /// The places of the contents and of their end.
  final int _contents,
  final int _end,
) {
  factory(Uint8List bytes) => _Der._at(bytes, 0, bytes.length);

  factory _at(Uint8List bytes, int start, int limit) {
    int next(int at) => at < limit ? bytes[at] : throw _wrong;
    var at = start + 2;
    var length = next(start + 1);
    if (length > 0x7f) {
      final count = length & 0x7f;
      if (count == 0 || count > 4) throw _wrong;
      length = 0;
      for (var i = 0; i < count; i++) {
        length = length << 8 | next(at++);
      }
    }
    if (at + length > limit) throw _wrong;
    return ._(bytes, bytes[start], at, at + length);
  }

  static const _wrong = TlsFailure('Damaged key or certificate');

  /// The contents as values.
  late final List<_Der> parts = () {
    final parts = <_Der>[];
    for (var at = _contents; at < _end; at = parts.last._end) {
      parts.add(_Der._at(_bytes, at, _end));
    }
    return parts;
  }();

  _Der operator [](int index) =>
      index < parts.length ? parts[index] : throw _wrong;

  /// The contents.
  Uint8List get contents => Uint8List.sublistView(_bytes, _contents, _end);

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
  final Uint8List data,
) {
  /// What is around each label.
  static const _dashes = '-----';
  static const _begin = '${_dashes}BEGIN ';

  /// The parts of [text], which are none if it is something else.
  static List<PemPart> parse(String text) => [
    for (final part in text.split(_begin).skip(1))
      if (part.split(_dashes) case [final label, final body, final end, _, ...]
          when end.startsWith('END '))
        ._read(label, body),
  ];

  factory _read(String label, String body) {
    final data = [
      for (final line in const LineSplitter().convert(body))
        // Old files of keys say there how the password protects them.
        if (!line.contains(':')) line.trim(),
    ].join();
    try {
      return PemPart(label, base64.decode(data));
    } on FormatException {
      throw _Der._wrong;
    }
  }
}
