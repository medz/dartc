import 'dart:convert';
import 'dart:typed_data';

/// Decodes [bytes] in chunks that end at [splits], with one decoder.
String chunked(List<int> bytes, List<int> splits, bool allowMalformed) {
  final out = StringBuffer();
  final sink = Utf8Decoder(allowMalformed: allowMalformed)
      .startChunkedConversion(StringConversionSink.fromStringSink(out));
  var at = 0;
  for (final split in [...splits, bytes.length]) {
    sink.add(Uint8List.sublistView(Uint8List.fromList(bytes), at, split));
    at = split;
  }
  sink.close();
  return out.toString();
}

/// What decoding [bytes] gives: the code units, or the error.
String outcome(String Function() decode) {
  try {
    return decode().codeUnits.map((unit) => unit.toRadixString(16)).join(' ');
  } on FormatException catch (error) {
    return 'FormatException: ${error.message} at ${error.offset}';
  }
}

/// Whether every way of cutting [bytes] in two or three decodes as the whole.
void compare(String name, List<int> bytes, bool allowMalformed) {
  final whole = outcome(
    () => utf8.decode(bytes, allowMalformed: allowMalformed),
  );
  var differ = 0;
  for (var a = 0; a <= bytes.length; a++) {
    if (outcome(() => chunked(bytes, [a], allowMalformed)) != whole) differ++;
    for (var b = a; b <= bytes.length && bytes.length < 40; b++) {
      if (outcome(() => chunked(bytes, [a, b], allowMalformed)) != whole) {
        differ++;
      }
    }
  }
  print('$name ${allowMalformed ? 'replaced' : 'strict'}: $whole');
  print('  chunked differently: $differ');
}

void main() {
  final valid = {
    'ascii': 'GET /a?b=1 HTTP/1.1 {"ok":true}'.codeUnits,
    'latin1': utf8.encode('Größe über ça'),
    'cjk': utf8.encode('中文字符串'),
    'emoji': utf8.encode('a😀b😀'),
    'mixed': utf8.encode('héllo 中文 😀 wörld'),
  };
  for (final MapEntry(key: name, value: bytes) in valid.entries) {
    compare(name, bytes, false);
  }
  // expect: ascii strict: 47 45 54 20 2f 61 3f 62 3d 31 20 48 54 54 50 2f 31 2e 31 20 7b 22 6f 6b 22 3a 74 72 75 65 7d
  // expect: "  chunked differently: 0"
  // expect: latin1 strict: 47 72 f6 df 65 20 fc 62 65 72 20 e7 61
  // expect: "  chunked differently: 0"
  // expect: cjk strict: 4e2d 6587 5b57 7b26 4e32
  // expect: "  chunked differently: 0"
  // expect: emoji strict: 61 d83d de00 62 d83d de00
  // expect: "  chunked differently: 0"
  // expect: mixed strict: 68 e9 6c 6c 6f 20 4e2d 6587 20 d83d de00 20 77 f6 72 6c 64
  // expect: "  chunked differently: 0"
  final malformed = {
    'invalid byte': [0x61, 0xff, 0x62],
    'overlong': [0x61, 0xc0, 0x80, 0xe0, 0x80, 0x80],
    'surrogate': [0x61, 0xed, 0xa0, 0x80, 0x62],
    'too large': [0xf4, 0x90, 0x80, 0x80, 0xf5],
    'lone continuation': [0x80, 0x61, 0xbf],
    'truncated three': [0x61, 0xe4, 0xb8],
    'truncated four': [0x61, 0xf0, 0x9f, 0x98],
    'cut in the middle': [0xe4, 0xb8, 0x61, 0xf0, 0x9f, 0x62],
  };
  for (final MapEntry(key: name, value: bytes) in malformed.entries) {
    compare(name, bytes, false);
    compare(name, bytes, true);
  }
  // expect: invalid byte strict: FormatException: Invalid UTF-8 byte at 1
  // expect: "  chunked differently: 5"
  // expect: invalid byte replaced: 61 fffd 62
  // expect: "  chunked differently: 0"
  // expect: overlong strict: FormatException: Invalid UTF-8 byte at 1
  // expect: "  chunked differently: 8"
  // expect: overlong replaced: 61 fffd fffd fffd fffd fffd
  // expect: "  chunked differently: 0"
  // expect: surrogate strict: FormatException: Encoded surrogate at 2
  // expect: "  chunked differently: 13"
  // expect: surrogate replaced: 61 fffd fffd fffd 62
  // expect: "  chunked differently: 0"
  // expect: too large strict: FormatException: Out of unicode range at 1
  // expect: "  chunked differently: 7"
  // expect: too large replaced: fffd fffd fffd fffd fffd
  // expect: "  chunked differently: 0"
  // expect: lone continuation strict: FormatException: Unexpected extension byte at 0
  // expect: "  chunked differently: 0"
  // expect: lone continuation replaced: fffd 61 fffd
  // expect: "  chunked differently: 0"
  // expect: truncated three strict: FormatException: Unfinished UTF-8 octet sequence at 3
  // expect: "  chunked differently: 14"
  // expect: truncated three replaced: 61 fffd
  // expect: "  chunked differently: 0"
  // expect: truncated four strict: FormatException: Unfinished UTF-8 octet sequence at 4
  // expect: "  chunked differently: 20"
  // expect: truncated four replaced: 61 fffd
  // expect: "  chunked differently: 0"
  // expect: cut in the middle strict: FormatException: Missing extension byte at 2
  // expect: "  chunked differently: 15"
  // expect: cut in the middle replaced: fffd 61 fffd 62
  // expect: "  chunked differently: 0"

  // Long input, so that words of eight bytes start on and off each sequence.
  final long = utf8.encode('Ça va 中文 😀 très bien! ' * 9);
  for (final offset in [0, 1, 3, 7]) {
    final view = Uint8List.sublistView(
      Uint8List(long.length + 8)..setRange(offset, offset + long.length, long),
      offset,
      offset + long.length,
    );
    var differ = 0;
    for (var a = 0; a <= long.length; a++) {
      if (chunked(view, [a], false) != utf8.decode(long)) differ++;
    }
    print('long at $offset: ${utf8.decode(view).length} units, $differ differ');
  }
  // expect: long at 0: 207 units, 0 differ
  // expect: long at 1: 207 units, 0 differ
  // expect: long at 3: 207 units, 0 differ
  // expect: long at 7: 207 units, 0 differ

  // Round trips, also of a lone surrogate and of a part of a string.
  for (final text in [
    'plain ASCII text that is long enough',
    'Größe über ça',
    '中文字符串測試',
    'a😀b',
    'héllo 中文 😀 wörld' * 3,
    'lone \ud800 and \udc00 surrogates',
  ]) {
    final bytes = utf8.encode(text);
    print('${bytes.length} bytes, back: ${utf8.decode(bytes) == text}');
  }
  // expect: 36 bytes, back: true
  // expect: 17 bytes, back: true
  // expect: 21 bytes, back: true
  // expect: 6 bytes, back: true
  // expect: 75 bytes, back: true
  // expect: 27 bytes, back: false
  print(utf8.encoder.convert('ab中😀cd', 1, 5)); // the code units 1 to 5
  // expect: [98, 228, 184, 173, 240, 159, 152, 128]
  print(utf8.encode('\ud83d')); // a first surrogate alone
  // expect: [239, 191, 189]
  print(utf8.encoder.convert('a\ud83d\ude00', 0, 2)); // its pair past the end
  // expect: [97, 239, 191, 189]
  print(utf8.encoder.convert('Größe über', 2, 7)); // a part of a Latin-1 one
  // expect: [195, 182, 195, 159, 101, 32, 195, 188]

  // Ranges, lists that are not typed and byte order marks.
  final bytes = utf8.encode('xx héllo 中文 😀 yy');
  print(
    utf8.decode(bytes.sublist(3, 21)) == utf8.decoder.convert(bytes, 3, 21),
  ); // expect: true
  print(utf8.decoder.convert(List.of(bytes), 3, 21)); // expect: héllo 中文 😀
  print(
    outcome(() => utf8.decoder.convert([0x61, 0x62, 0xe4, 0xb8], 1)),
  ); // expect: FormatException: Unfinished UTF-8 octet sequence at 4
  print(
    outcome(() => utf8.decode(List.of([0x61, 0x80]))),
  ); // expect: FormatException: Unexpected extension byte at 1
  final bom = [0xef, 0xbb, 0xbf, 0x61, 0xc3, 0xa9];
  print(outcome(() => utf8.decode(bom))); // expect: 61 e9
  for (var a = 0; a <= bom.length; a++) {
    print(outcome(() => chunked(bom, [a], false)));
  }
  // expect: 61 e9
  // expect: 61 e9
  // expect: 61 e9
  // expect: 61 e9
  // expect: 61 e9
  // expect: 61 e9
  // expect: 61 e9
}
