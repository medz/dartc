part of 'convert.dart';

/// Encodes text as bytes.
abstract class const Encoding() extends Codec<String, List<int>> {
  @override
  Converter<String, List<int>> get encoder;

  @override
  Converter<List<int>, String> get decoder;

  /// Collects all bytes and then decodes them.
  Future<String> decodeStream(Stream<List<int>> byteStream) async {
    final pieces = await byteStream.toList();
    if (pieces.length == 1) return decode(pieces.single);
    if (pieces.every((piece) => piece is Uint8List)) {
      final bytes = BytesBuilder(copy: false);
      pieces.forEach(bytes.add);
      return decode(bytes.takeBytes());
    }
    // A number that is no byte is left to the decoder.
    return decode([for (final piece in pieces) ...piece]);
  }

  /// The name that IANA prefers, in lower case.
  String get name;

  /// The encoding that IANA registers as [name] in any case, if it is here.
  static Encoding? getByName(String? name) => switch (name?.toLowerCase()) {
    'utf-8' || 'csutf8' => utf8,
    'iso-8859-1' ||
    'iso_8859-1:1987' ||
    'iso-ir-100' ||
    'iso_8859-1' ||
    'latin1' ||
    'l1' ||
    'ibm819' ||
    'cp819' ||
    'csisolatin1' => latin1,
    'us-ascii' ||
    'iso-ir-6' ||
    'ansi_x3.4-1968' ||
    'ansi_x3.4-1986' ||
    'iso_646.irv:1991' ||
    'iso646-us' ||
    'us' ||
    'ibm367' ||
    'cp367' ||
    'csascii' => ascii,
    _ => null,
  };
}
