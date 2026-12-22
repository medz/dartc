part of 'convert.dart';

const AsciiCodec ascii = AsciiCodec();

/// Encodes text of ASCII characters.
final class const AsciiCodec({final bool _allowInvalid = false})
    extends Encoding {
  @override
  String get name => 'us-ascii';

  @override
  Uint8List encode(String input) => encoder.convert(input);

  /// Decodes a value above 0x7f as U+FFFD if [allowInvalid], and otherwise
  /// throws a [FormatException].
  @override
  String decode(List<int> bytes, {bool? allowInvalid}) =>
      AsciiDecoder(allowInvalid: allowInvalid ?? _allowInvalid).convert(bytes);

  @override
  AsciiEncoder get encoder => const AsciiEncoder();

  @override
  AsciiDecoder get decoder => AsciiDecoder(allowInvalid: _allowInvalid);
}

final class const AsciiEncoder() extends _SubsetEncoder {
  this : super(0x7f);
}

final class const AsciiDecoder({bool allowInvalid = false})
    extends _SubsetDecoder {
  this : super(allowInvalid, 0x7f);
}
