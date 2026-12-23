import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Compression against the gzip and python of the system, and what the
/// documentation comments of dart:io say.
void main() {
  for (final data in samples()) {
    options(data);
    parts(data);
  }
  others();
  dictionaries();
  failures();
}

/// Data of different kinds and sizes.
Iterable<Uint8List> samples() sync* {
  yield Uint8List(0);
  yield utf8.encode('a');
  yield utf8.encode('abcabcabcabcabcabc');
  final random = Random(7);
  yield Uint8List.fromList([
    for (var i = 0; i < 100000; i++) random.nextInt(256),
  ]);
  yield Uint8List(300000);
  final words = ['the ', 'window ', 'of ', 'data ', 'and ', 'some ', 'more '];
  final text = StringBuffer();
  for (var i = 0; i < 40000; i++) {
    text.write(words[random.nextInt(words.length)]);
    if (i % 11 == 0) text.write(random.nextInt(100000));
  }
  yield utf8.encode('$text');
  // Counts like those of Fibonacci give the longest codes.
  final skewed = BytesBuilder();
  for (var i = 0, a = 1, b = 1; i < 20; i++) {
    skewed.add(List.filled(a, i));
    (a, b) = (b, a + b);
  }
  yield skewed.takeBytes()..shuffle(random);
}

bool same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

void options(Uint8List data) {
  assert(same(zlib.decode(zlib.encode(data)), data));
  assert(same(gzip.decode(gzip.encode(data)), data));
  // A decoder tells zlib from gzip itself.
  assert(same(zlib.decode(gzip.encode(data)), data));
  for (var level = -1; level <= 9; level++) {
    final codec = ZLibCodec(level: level);
    assert(same(codec.decode(codec.encode(data)), data));
  }
  for (var strategy = 0; strategy <= 4; strategy++) {
    for (final windowBits in [8, 9, 15]) {
      final codec = ZLibCodec(
        strategy: strategy,
        windowBits: windowBits,
        memLevel: windowBits - 7 + strategy ~/ 4,
        raw: windowBits.isOdd,
      );
      assert(same(codec.decode(codec.encode(data)), data));
    }
  }
}

/// The result does not depend on where the input is cut.
void parts(Uint8List data) {
  final whole = gzip.encode(data);
  for (final size in [1, 7, 1000, 70000]) {
    if (data.length ~/ size > 30000) continue;
    List<int> converted(
      Converter<List<int>, List<int>> converter,
      List<int> input,
    ) {
      final result = <int>[];
      final sink = converter.startChunkedConversion(
        ChunkedConversionSink.withCallback(
          (parts) => parts.forEach(result.addAll),
        ),
      );
      for (var i = 0; i < input.length; i += size) {
        final end = min(i + size, input.length);
        sink.add(Uint8List.sublistView(Uint8List.fromList(input), i, end));
      }
      sink.close();
      return result;
    }

    if (whole.length ~/ size < 3000) {
      assert(same(converted(gzip.decoder, whole), data));
    }
    if (data.length ~/ size < 3000) {
      assert(same(gzip.decode(converted(gzip.encoder, data)), data));
    }
  }

  // All that was added so far can be read after a flush.
  final compress = RawZLibFilter.deflateFilter(raw: true);
  final decompress = RawZLibFilter.inflateFilter(raw: true);
  final result = <int>[];
  for (var i = 0; i < data.length; i += 50000) {
    final end = min(i + 50000, data.length);
    compress.process(data, i, end);
    while (true) {
      final part = compress.processed();
      if (part == null) break;
      decompress.process(part, 0, part.length);
      while (true) {
        final read = decompress.processed();
        if (read == null) break;
        result.addAll(read);
      }
    }
    assert(result.length == end);
  }
  assert(same(result, data));
}

/// Independent tools read and write the same formats.
void others() {
  final home = Directory.systemTemp.createTempSync();
  try {
    var index = 0;
    for (final data in samples()) {
      final file = File('${home.path}/${index++}')..writeAsBytesSync(data);
      for (final level in ['-1', '-6', '-9']) {
        final result = Process.runSync('gzip', [
          level,
          '-c',
          file.path,
        ], stdoutEncoding: null);
        final other = result.stdout as List<int>;
        assert(same(gzip.decode(other), data));
        final ours = GZipCodec(level: -int.parse(level)).encode(data);
        // About as small as those of zlib.
        assert(ours.length <= other.length * 1.02 + 20);
        final packed = File('${file.path}$level.gz')..writeAsBytesSync(ours);
        final check = Process.runSync('gzip', [
          '-dc',
          packed.path,
        ], stdoutEncoding: null);
        assert(check.exitCode == 0);
        assert(same(check.stdout as List<int>, data));
      }
    }
  } finally {
    home.deleteSync(recursive: true);
  }
  // Compressed members one after the other, and what is no member after them.
  final two = [
    ...gzip.encode([1, 2]),
    ...gzip.encode([3]),
  ];
  assert(same(gzip.decode(two), [1, 2, 3]));
  assert(same(gzip.decode([...two, 0, 0, 0]), [1, 2, 3]));
  assert(same(ZLibDecoder().convert(two), [1, 2]));
  // A header with a name, a comment, extra data and its own checksum.
  final header = [
    0x1f, 0x8b, 8, 0x1e, 0, 0, 0, 0, 0, 3, //
    2, 0, 9, 9, 0x61, 0, 0x62, 0,
  ];
  var crc = 0xffffffff;
  for (final byte in header) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = crc >> 1 ^ (crc & 1) * 0xedb88320;
    }
  }
  crc ^= 0xffffffff;
  final rest = gzip.encode([5]).skip(10);
  assert(
    same(gzip.decode([...header, crc & 0xff, crc >> 8 & 0xff, ...rest]), [5]),
  );
  assert(throws(() => gzip.decode([...header, 0, 0, ...rest])));
}

void dictionaries() {
  final dictionary = utf8.encode('some words that are common in the data');
  final data = utf8.encode('the data and some words that are common');
  // Data that is not compressed needs none, but the format can still name one.
  final stored = ZLibCodec(level: 0, dictionary: dictionary);
  assert(same(stored.decode(stored.encode(data)), data));
  // The furthest that a repetition can go back.
  final random = Random(5);
  final far = [for (var i = 0; i < 32768; i++) random.nextInt(256)];
  final repeated = zlib.encode([...far, ...far]);
  assert(
    repeated.length < 34000 && same(zlib.decode(repeated), [...far, ...far]),
  );
  for (final raw in [false, true]) {
    final codec = ZLibCodec(dictionary: dictionary, raw: raw);
    final encoded = codec.encode(data);
    assert(encoded.length < ZLibCodec(raw: raw).encode(data).length);
    assert(same(codec.decode(encoded), data));
    if (!raw) assert(throws(() => zlib.decode(encoded)));
  }
}

bool throws(void Function() body) {
  try {
    body();
  } on FormatException {
    return true;
  }
  return false;
}

void failures() {
  final data = [for (final sample in samples().take(6)) ...sample.take(500)];
  for (final codec in [zlib, gzip, ZLibCodec(raw: true)]) {
    final encoded = codec.encode(data);
    assert(codec.decode(const []).isEmpty);
    for (var i = 1; i < encoded.length; i++) {
      assert(throws(() => codec.decode(encoded.sublist(0, i))));
    }
  }
  // Damage is found, unless it is in bits that mean nothing.
  final encoded = zlib.encode(data);
  for (var i = 0; i < encoded.length; i++) {
    final damaged = [...encoded]..[i] ^= 1 << i % 8;
    assert(
      throws(() {
        if (same(zlib.decode(damaged), data)) throw const FormatException();
      }),
    );
  }
  assert(throws(() => zlib.decode([1, 2, 3, 4])));
  for (final build in [
    () => ZLibCodec(level: 10),
    () => ZLibCodec(windowBits: 7),
    () => ZLibEncoder(memLevel: 0),
    () => ZLibEncoder(strategy: 5),
  ]) {
    try {
      build();
      assert(false);
    } on RangeError {
      // Out of the range that ZLibOption tells.
    }
  }
}
