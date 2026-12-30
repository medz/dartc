import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';

/// The result of [converter] for [input] cut into three at every two places.
void _expectPieces<T, R>(
  Converter<List<T>, R> converter,
  List<T> input,
  void Function(List<R> results) check,
) {
  for (var i = 0; i <= input.length; i++) {
    for (var j = i; j <= input.length; j++) {
      final results = <R>[];
      converter.startChunkedConversion(
          ChunkedConversionSink.withCallback(results.addAll),
        )
        ..add(input.sublist(0, i))
        ..add(input.sublist(i, j))
        ..add(input.sublist(j))
        ..close();
      check(results);
    }
  }
}

/// A buffer that takes text alone.
final class _Texts() extends StringBuffer {
  @override
  void write(Object? object) => super.write(object as String);
}

/// Checks [text] for every cut of [bytes] into three, wherever it goes.
void _expectText(Utf8Decoder decoder, List<int> bytes, String text) {
  _expectPieces(decoder, bytes, (results) => expect(results.join(), text));
  // What is no byte is as wrong as 0xff.
  final list = Uint8List.fromList([
    for (final byte in bytes) byte & ~0xff == 0 ? byte : 0xff,
  ]);
  for (var i = 0; i <= list.length; i++) {
    for (var j = i; j <= list.length; j++) {
      for (final buffer in [StringBuffer(), _Texts()]) {
        decoder.startChunkedConversion(
            StringConversionSink.fromStringSink(buffer),
          )
          ..add(Uint8List.sublistView(list, 0, i))
          ..addSlice(list, i, j, false)
          ..addSlice(list, j, list.length, true);
        expect(buffer.toString(), text);
      }
    }
  }
}

/// Characters of each length in UTF-8, at the bounds of the lengths.
final _characters = {
  '\x7f': [0x7f],
  '\x80': [0xc2, 0x80],
  '\u07ff': [0xdf, 0xbf],
  '\u0800': [0xe0, 0xa0, 0x80],
  '\ud7ff': [0xed, 0x9f, 0xbf],
  '\ue000': [0xee, 0x80, 0x80],
  '\uffff': [0xef, 0xbf, 0xbf],
  '\u{10000}': [0xf0, 0x90, 0x80, 0x80],
  '\u{10ffff}': [0xf4, 0x8f, 0xbf, 0xbf],
};

void _checkUtf8() {
  final text = _characters.keys.join(),
      bytes = [for (final bytes in _characters.values) ...bytes];
  for (var padding = 0; padding < 9; padding++) {
    final wide = '${'a' * padding}$text', narrow = '${'a' * padding}é\xff';
    expect(utf8.encode(wide), [...List.filled(padding, 0x61), ...bytes]);
    for (final text in [wide, narrow, 'a' * padding]) {
      final encoded = utf8.encode(text);
      expect(utf8.decode(encoded), text);
      expect(utf8.decode([...encoded]), text);
      expect(utf8.decoder.convert(Uint8List.sublistView(encoded, 0)), text);
    }
  }
  _expectText(utf8.decoder, bytes, text);
  _expectText(utf8.decoder, utf8.encode('aé\xff'), 'aé\xff');
  for (var i = 0; i <= text.length; i++) {
    final results = <int>[];
    utf8.encoder.startChunkedConversion(
        ByteConversionSink.withCallback(results.addAll),
      )
      ..add(text.substring(0, i))
      ..add(text.substring(i))
      ..close();
    expect(results, bytes);
  }
  expect(utf8.encode('a\udc00\ud800b\ud800'), [
    ...[0x61, 0xef, 0xbf, 0xbd, 0xef, 0xbf, 0xbd],
    ...[0x62, 0xef, 0xbf, 0xbd],
  ]);
}

void _checkMalformed() {
  // Chapter 3.9 of the Unicode Standard, tables 3-8 to 3-11.
  const cases = {
    [0xc0, 0xaf, 0xe0, 0x80, 0xbf, 0xf0, 0x81, 0x82, 0x41]: '��������A',
    [0xed, 0xa0, 0x80, 0xed, 0xbf, 0xbf, 0xed, 0xaf, 0x41]: '��������A',
    [0xf4, 0x91, 0x92, 0x93, 0xff, 0x41, 0x80, 0xbf, 0x42]: '�����A��B',
    [0xe1, 0x80, 0xe2, 0xf0, 0x91, 0x92, 0xf1, 0xbf, 0x41]: '����A',
    [0x41, 300, -1, 0xe2, 0x82]: 'A���',
  };
  const lenient = Utf8Decoder(allowMalformed: true);
  cases.forEach((bytes, text) {
    expect(lenient.convert(bytes), text);
    _expectText(lenient, bytes, text);
    expect(() => utf8.decode(bytes), throwsFormatException);
    expect(
      () =>
          utf8.decoder.startChunkedConversion(
              StringConversionSink.from(
                StringConversionSink.withCallback((_) {}),
              ),
            )
            ..add(bytes)
            ..close(),
      throwsFormatException,
    );
  });
  expect(
    () => utf8.decode(Uint8List.fromList([0x61, 0x62, 0xff])),
    throwsA(isA<FormatException>().having((e) => e.offset, 'offset', 2)),
  );
}

void _checkMark() {
  const marked = [0xef, 0xbb, 0xbf, 0x61, 0xef, 0xbb, 0xbf];
  expect(utf8.decode(marked), 'a\ufeff');
  _expectText(utf8.decoder, marked, 'a\ufeff');
}

void _checkBase64() {
  // Section 10 of RFC 4648.
  const vectors = {
    '': '',
    'f': 'Zg==',
    'fo': 'Zm8=',
    'foo': 'Zm9v',
    'foob': 'Zm9vYg==',
    'fooba': 'Zm9vYmE=',
    'foobar': 'Zm9vYmFy',
  };
  vectors.forEach((text, encoded) {
    expect(base64.encode(text.codeUnits), encoded);
    expect(base64.decode(encoded), text.codeUnits);
  });

  // All sextets in order.
  final bytes = Uint8List(48);
  for (var i = 0; i < 64; i++) {
    final bit = 6 * i;
    bytes[bit ~/ 8] |= i << 2 >> bit % 8;
    if (bit % 8 > 2) bytes[bit ~/ 8 + 1] |= i << 10 - bit % 8;
  }
  const letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
  expect(base64.encode(bytes), '${letters}0123456789+/');
  expect(base64Url.encode(bytes), '${letters}0123456789-_');
  expect(base64.decode('${letters}0123456789-_'), bytes);

  _expectPieces(
    base64.encoder,
    bytes.sublist(0, 13),
    (results) => expect(results.join(), base64.encode(bytes.sublist(0, 13))),
  );
  for (final wrong in [
    'A',
    'AA=',
    'A===',
    'AB==',
    'A*==',
    'AA==AAAA',
    'AA\n=',
  ]) {
    expect(() => base64.decode(wrong), throwsFormatException, reason: wrong);
  }
  _checkBase64Decoding(bytes.sublist(0, 14));

  expect(base64.normalize('-_%2BA'), '+/+A');
  expect(base64.normalize('AA%3d%3D'), 'AA==');
  for (final same in ['', 'AA==', 'AAA=', 'AbC9+/09']) {
    expect(base64.normalize(same), same);
  }
  expect(base64.normalize('AAA'), 'AAA=');
  expect(base64.normalize('ab_-cd-%5F12'), 'ab/+cd+/12==');
  expect(base64.normalize('*AA*', 1, 3), '*AA==*');
  expect(base64.normalize('*AA%3D=*', 1, 7), '*AA==*');
  expect(base64.normalize('x_AA*', 1, 4), 'x/AA=*');
  expect(() => base64.normalize('AA='), throwsFormatException);
}

/// Decodes [bytes] cut anywhere, and names the character that is none.
void _checkBase64Decoding(Uint8List bytes) {
  final encoded = base64.encode(bytes);
  for (var i = 0; i <= encoded.length; i++) {
    for (var j = i; j <= encoded.length; j++) {
      final results = <int>[];
      base64.decoder.startChunkedConversion(
          ChunkedConversionSink.withCallback(
            (parts) => results.addAll(parts.expand((part) => part)),
          ),
        )
        ..add(encoded.substring(0, i))
        ..add(encoded.substring(i, j))
        ..add(encoded.substring(j))
        ..close();
      expect(results, bytes);
    }
  }
  // The character that is none is named, in a whole group and in the last one.
  // Also one above 0xff, whose low byte is a sextet.
  for (final (wrong, at) in [
    ('*AAAAAAA', 0),
    ('A*AAAAAA', 1),
    ('AAAAAA*A', 6),
    ('AAAA=AAA', 4),
    ('AA\u0141AAAAA', 2),
    ('AAA\u0141AAAA', 3),
    ('AAAAA*==', 5),
  ]) {
    expect(
      () => base64.decode(wrong),
      throwsA(isA<FormatException>().having((e) => e.offset, 'offset', at)),
      reason: wrong,
    );
  }
  expect(base64.decoder.convert('*Zm9v*', 1, 5), 'foo'.codeUnits);
}

void _checkJsonText() {
  final object = {
    'a': [1, -2.5, true, false, null, <Object>[], <String, Object>{}],
    '"\\\b\f\n\r\t\x01/é€\u{1f600}\ud800': 'x',
  };
  const text =
      r'{"a":[1,-2.5,true,false,null,[],{}],'
      '"\\"\\\\\\b\\f\\n\\r\\t\\u0001/é€\u{1f600}\\ud800":"x"}';
  expect(json.encode(object), text);
  expect(utf8.decode(JsonUtf8Encoder().convert(object)), text);
  for (final size in [1, 2, 7]) {
    final pieces = <List<int>>[];
    JsonUtf8Encoder(null, null, size)
        .startChunkedConversion(
          ChunkedConversionSink.withCallback(pieces.addAll),
        )
        .add(object);
    expect(
      pieces.take(pieces.length - 1).map((piece) => piece.length),
      everyElement(size),
    );
    expect(utf8.decode([for (final piece in pieces) ...piece]), text);
  }
  expect(json.decode(text), object);
  expect(
    const JsonEncoder.withIndent('  ').convert(<String, Object?>{
      'a': [1, <Object>[]],
      'b': <String, Object>{},
    }),
    '''
{
  "a": [
    1,
    []
  ],
  "b": {}
}''',
  );
}

/// Maps that follow each other in a list may have their names in common, but
/// none sees what another gains or loses.
void _checkJsonMaps() {
  List<Map<String, Object?>> decode() => (json.decode(
    '[${List.filled(3, '{"a":1,"b":2,"c":3}').join(',')}]',
  ) as List).cast();
  void check(void Function(Map<String, Object?> map) change, String changed) {
    for (var i = 0; i < 3; i++) {
      final maps = decode();
      change(maps[i]);
      for (var j = 0; j < 3; j++) {
        final text = i == j ? changed : '{"a":1,"b":2,"c":3}';
        expect(json.encode(maps[j]), text);
        expect(maps[j]['b'], (json.decode(text) as Map)['b']);
      }
    }
  }

  check((map) => map['d'] = 4, '{"a":1,"b":2,"c":3,"d":4}');
  check((map) => map['b'] = 4, '{"a":1,"b":4,"c":3}');
  check((map) => map.remove('b'), '{"a":1,"c":3}');
  check((map) => map.removeWhere((name, _) => name != 'b'), '{"b":2}');
  check((map) => map.clear(), '{}');
  // The first map can lend its keys before it has a lookup table.
  final maps = json.decode(
    '[{},{"a":1,"b":"kept"}]',
    reviver: (key, value) => key == 0 ? const {'a': 0, 'b': 0} : value,
  ) as List;
  final second = maps[1] as Map<String, Object?>;
  second.removeWhere((key, _) => key == 'a');
  expect(second['b'], 'kept');
  expect(json.decode('[{"a":1,"b":2},{"a":3,"a":4},{"b":5}]'), [
    {'a': 1, 'b': 2},
    {'a': 4},
    {'b': 5},
  ]);
}

void _checkJsonErrors() {
  for (final wrong in [
    ...['', ' ', '[', ']', '[1', '[1,', '[1,]', '[,1]', '{', '{"a"', '{"a":'],
    ...['{"a":1,}', '{a:1}', '{1:1}', '[1}', '{"a":1]', '1 2', '[] x', 'tru'],
    ...['nulll', '01', '-', '1.', '.5', '1e', '1e+', '+1', '-01', '0x1'],
    ...['"', r'"\', r'"\x"', r'"\u12g4"', r'"\u12', '"\n"', "'a'", 'NaN'],
    ...['\u00a01', '//\n1'],
  ]) {
    expect(() => json.decode(wrong), throwsFormatException, reason: wrong);
  }
  final cyclic = <Object?>[];
  cyclic.add({'a': cyclic});
  expect(() => json.encode(cyclic), throwsA(isA<JsonCyclicError>()));
  expect(json.encode([cyclic.sublist(0, 0), cyclic.sublist(0, 0)]), '[[],[]]');
  expect(
    () => json.encode([1, double.nan]),
    throwsA(
      isA<JsonUnsupportedObjectError>()
          .having((e) => e.cause, 'cause', isA<NoSuchMethodError>())
          .having((e) => e.partialResult, 'partialResult', '[1,'),
    ),
  );
  expect(
    () => json.encode(Object(), toEncodable: (object) => object),
    throwsA(
      isA<JsonUnsupportedObjectError>().having((e) => e.cause, 'cause', null),
    ),
  );
}

void _checkJsonNumbers() {
  const numbers = {
    '0': 0,
    '-0': 0,
    '-0e0': -0.0,
    '-12': -12,
    '9223372036854775807': 9223372036854775807,
    '-9223372036854775808': -9223372036854775808,
    '9223372036854775808': 9223372036854775808.0,
    '18446744073709551616': 18446744073709551616.0,
    '-18446744073709551615': -18446744073709551616.0,
    '1.5': 1.5,
    '0.1': 0.1,
    '12345678901234567890.5e-3': 12345678901234567.8905,
    '1e22': 1e22,
    '1E+23': 1e23,
    '2.2250738585072014e-308': 2.2250738585072014e-308,
    '-0.0': -0.0,
    '1e400': double.infinity,
  };
  numbers.forEach((text, value) {
    final decoded = json.decode(' $text ');
    expect(decoded, value, reason: text);
    expect(decoded is int, value is int, reason: text);
    expect((decoded as num).isNegative, value.isNegative, reason: text);
  });
}

void _checkJsonCallbacks() {
  final calls = <Object?>[];
  final result = json.decode(
    '{"a":[1,{"b":2}],"c":3}',
    reviver: (key, value) {
      calls.add('$key=$value');
      return value is int ? value * 10 : value;
    },
  );
  expect(calls, [
    ...['0=1', 'b=2', '1={b: 20}', 'a=[10, {b: 20}]', 'c=3'],
    'null={a: [10, {b: 20}], c: 30}',
  ]);
  expect(result, {
    'a': [
      10,
      {'b': 20},
    ],
    'c': 30,
  });
  final converted = <Object?>[];
  expect(
    json.encode(
      {
        'x': #x,
        'y': [
          {1: #y},
        ],
      },
      toEncodable: (object) {
        converted.add(object);
        return object is Map ? object.values.toList() : '$object';
      },
    ),
    '{"x":"Symbol(\\"x\\")","y":[["Symbol(\\"y\\")"]]}',
  );
  expect(converted, [
    #x,
    {1: #y},
    #y,
  ]);
}

void _checkLines() {
  const text = 'a\n\nb\r\nc\r\rdeéĀ\n\re';
  const lines = ['a', '', 'b', 'c', '', 'deéĀ', '', 'e'];
  expect(const LineSplitter().convert(text), lines);
  expect(LineSplitter.split('$text\r\n'), lines);
  expect(LineSplitter.split(text, 1, 4), ['', '', 'b']);
  for (var i = 0; i <= text.length; i++) {
    final results = <String>[];
    const LineSplitter().startChunkedConversion(
        ChunkedConversionSink.withCallback(results.addAll),
      )
      ..add(text.substring(0, i))
      ..add('')
      ..add(text.substring(i))
      ..close();
    expect(results, lines, reason: 'cut at $i');
  }
}

final class _Added<T>(final List<T> _values) implements Sink<T> {
  @override
  void add(T data) => _values.add(data);

  @override
  void close() {}
}

/// Calling [Sink.close] more than once does nothing.
void _checkClosedTwice() {
  void check<S, T>(Sink<S> Function(Sink<T>) start, S piece, T rest) {
    final added = <T>[];
    start(_Added(added))
      ..add(piece)
      ..close()
      ..close();
    expect(added, [rest]);
  }

  check(utf8.encoder.startChunkedConversion, '\ud800', [0xef, 0xbf, 0xbd]);
  check(const Utf8Decoder(allowMalformed: true).startChunkedConversion, [
    0xc2,
  ], '\ufffd');
  check(base64.encoder.startChunkedConversion, [0], 'AA==');
  check(const LineSplitter().startChunkedConversion, 'a', 'a');
  check(json.decoder.startChunkedConversion, '1', 1);
  final counts = <int>[];
  ByteConversionSink.withCallback((all) => counts.add(all.length))
    ..add([1, 2])
    ..close()
    ..close();
  expect(counts, [2]);
}

Future<void> _checkStreams() async {
  final bytes = utf8.encode('{"a":"é€"}\n[1]');
  final lines = await Stream.fromIterable([
    for (final byte in bytes) [byte],
  ]).transform(utf8.decoder).transform(const LineSplitter()).toList();
  expect(lines, ['{"a":"é€"}', '[1]']);
  expect(
    Stream.value([0xff]).transform(utf8.decoder).toList(),
    throwsFormatException,
  );
  expect(
    await json
        .fuse(utf8)
        .decoder
        .bind(Stream.value(bytes.sublist(0, 13)))
        .single,
    {'a': 'é€'},
  );
}

void main() {
  test('UTF-8 in each length and cut anywhere', _checkUtf8);
  test('malformed UTF-8 in both modes', _checkMalformed);
  test('a byte order mark is left out only at the start', _checkMark);
  test('base64', _checkBase64);
  test('JSON text', _checkJsonText);
  test('JSON maps', _checkJsonMaps);
  test('JSON that is refused', _checkJsonErrors);
  test('JSON numbers', _checkJsonNumbers);
  test('the order of the JSON callbacks', _checkJsonCallbacks);
  test('lines', _checkLines);
  test('sinks close once', _checkClosedTwice);
  test('conversions of streams', _checkStreams);
}
