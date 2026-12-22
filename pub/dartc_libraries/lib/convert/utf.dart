part of 'convert.dart';

/// What stands for a character that cannot be decoded.
const int unicodeReplacementCharacterRune = 0xFFFD;

/// The mark that a text in UTF-8 can begin with.
const int unicodeBomCharacterRune = 0xFEFF;

const Utf8Codec utf8 = Utf8Codec();

/// Encodes text as UTF-8.
final class const Utf8Codec({final bool _allowMalformed = false})
    extends Encoding {
  @override
  String get name => 'utf-8';

  /// Leaves out a byte order mark at the start. Replaces what is not UTF-8 if
  /// [allowMalformed], and otherwise throws a [FormatException].
  @override
  String decode(List<int> codeUnits, {bool? allowMalformed}) =>
      Utf8Decoder(allowMalformed: allowMalformed ?? _allowMalformed)
          .convert(codeUnits);

  @override
  Uint8List encode(String input) => encoder.convert(input);

  @override
  Utf8Encoder get encoder => const Utf8Encoder();

  @override
  Utf8Decoder get decoder => Utf8Decoder(allowMalformed: _allowMalformed);
}
