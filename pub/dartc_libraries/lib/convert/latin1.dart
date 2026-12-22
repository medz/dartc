part of 'convert.dart';

const Latin1Codec latin1 = Latin1Codec();

/// Encodes text of Latin-1 characters.
final class const Latin1Codec({final bool _allowInvalid = false})
    extends Encoding {
  @override
  String get name => 'iso-8859-1';

  @override
  Uint8List encode(String input) => encoder.convert(input);

  /// Decodes a value above 0xff as U+FFFD if [allowInvalid], and otherwise
  /// throws a [FormatException].
  @override
  String decode(List<int> bytes, {bool? allowInvalid}) =>
      Latin1Decoder(allowInvalid: allowInvalid ?? _allowInvalid).convert(bytes);

  @override
  Latin1Encoder get encoder => const Latin1Encoder();

  @override
  Latin1Decoder get decoder => Latin1Decoder(allowInvalid: _allowInvalid);
}

final class const Latin1Encoder() extends _SubsetEncoder {
  this : super(0xff);
}

final class const Latin1Decoder({bool allowInvalid = false})
    extends _SubsetDecoder {
  this : super(allowInvalid, 0xff);
}
