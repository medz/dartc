part of 'io.dart';

/// Compresses and decompresses in the format of zlib.
const ZLibCodec zlib = ZLibCodec._default();

/// Compresses and decompresses in the format of gzip.
const GZipCodec gzip = GZipCodec._default();

/// What zlib and gzip can be told.
abstract final class ZLibOption() {
  /// The binary logarithm of how far back a repetition may be.
  static const int minWindowBits = 8;
  static const int maxWindowBits = 15;
  static const int defaultWindowBits = 15;

  /// From fast to small. The lowest stands for the default.
  static const int minLevel = -1;
  static const int maxLevel = 9;
  static const int defaultLevel = 6;

  /// How much memory compression may take.
  static const int minMemLevel = 1;
  static const int maxMemLevel = 9;
  static const int defaultMemLevel = 8;

  /// For data that consists mostly of small values with a random distribution.
  static const int strategyFiltered = 1;

  /// Without a search for repetitions.
  static const int strategyHuffmanOnly = 2;

  /// Only repetitions of one byte.
  static const int strategyRle = 3;

  /// Without codes made for the data.
  static const int strategyFixed = 4;
  static const int strategyDefault = 0;
}

void _checkOptions(int level, int windowBits, int memLevel, int strategy) {
  RangeError.checkValueInInterval(
    level,
    ZLibOption.minLevel,
    ZLibOption.maxLevel,
    'level',
  );
  RangeError.checkValueInInterval(
    memLevel,
    ZLibOption.minMemLevel,
    ZLibOption.maxMemLevel,
    'memLevel',
  );
  RangeError.checkValueInInterval(
    strategy,
    ZLibOption.strategyDefault,
    ZLibOption.strategyFixed,
    'strategy',
  );
  _checkWindow(windowBits);
}

void _checkWindow(int windowBits) => RangeError.checkValueInInterval(
  windowBits,
  ZLibOption.minWindowBits,
  ZLibOption.maxWindowBits,
  'windowBits',
);

/// A codec for zlib, or gzip if [gzip] is true.
final class ZLibCodec extends Codec<List<int>, List<int>> {
  new({
    this.level = ZLibOption.defaultLevel,
    this.windowBits = ZLibOption.defaultWindowBits,
    this.memLevel = ZLibOption.defaultMemLevel,
    this.strategy = ZLibOption.strategyDefault,
    this.dictionary,
    this.raw = false,
    this.gzip = false,
  }) {
    _checkOptions(level, windowBits, memLevel, strategy);
  }

  const new _default()
    : level = ZLibOption.defaultLevel,
      windowBits = ZLibOption.defaultWindowBits,
      memLevel = ZLibOption.defaultMemLevel,
      strategy = ZLibOption.strategyDefault,
      raw = false,
      gzip = false,
      dictionary = null;

  /// Whether compressed data has the header and checksum of gzip.
  final bool gzip;
  final int level;
  final int memLevel;
  final int strategy;
  final int windowBits;

  /// Whether compressed data has neither header nor checksum.
  final bool raw;

  /// Data that both sides know, so that repetitions of it are short.
  final List<int>? dictionary;

  @override
  ZLibEncoder get encoder => ZLibEncoder(
    gzip: gzip,
    level: level,
    windowBits: windowBits,
    memLevel: memLevel,
    strategy: strategy,
    dictionary: dictionary,
    raw: raw,
  );

  @override
  ZLibDecoder get decoder => ZLibDecoder(
    gzip: gzip,
    windowBits: windowBits,
    dictionary: dictionary,
    raw: raw,
  );
}

/// A codec for gzip, or zlib if [gzip] is false.
final class GZipCodec extends Codec<List<int>, List<int>> {
  new({
    this.level = ZLibOption.defaultLevel,
    this.windowBits = ZLibOption.defaultWindowBits,
    this.memLevel = ZLibOption.defaultMemLevel,
    this.strategy = ZLibOption.strategyDefault,
    this.dictionary,
    this.raw = false,
    this.gzip = true,
  }) {
    _checkOptions(level, windowBits, memLevel, strategy);
  }

  const new _default()
    : level = ZLibOption.defaultLevel,
      windowBits = ZLibOption.defaultWindowBits,
      memLevel = ZLibOption.defaultMemLevel,
      strategy = ZLibOption.strategyDefault,
      raw = false,
      gzip = true,
      dictionary = null;

  // These are as in [ZLibCodec].
  final bool gzip;
  final int level;
  final int memLevel;
  final int strategy;
  final int windowBits;
  final List<int>? dictionary;
  final bool raw;

  @override
  ZLibEncoder get encoder => ZLibEncoder(
    gzip: gzip,
    level: level,
    windowBits: windowBits,
    memLevel: memLevel,
    strategy: strategy,
    dictionary: dictionary,
    raw: raw,
  );

  @override
  ZLibDecoder get decoder => ZLibDecoder(
    gzip: gzip,
    windowBits: windowBits,
    dictionary: dictionary,
    raw: raw,
  );
}

/// Compresses.
final class ZLibEncoder({
  this.gzip = false,
  this.level = ZLibOption.defaultLevel,
  this.windowBits = ZLibOption.defaultWindowBits,
  this.memLevel = ZLibOption.defaultMemLevel,
  this.strategy = ZLibOption.strategyDefault,
  this.dictionary,
  this.raw = false,
}) extends Converter<List<int>, List<int>> {
  this {
    _checkOptions(level, windowBits, memLevel, strategy);
  }

  // These are as in [ZLibCodec].
  final bool gzip;
  final int level;
  final int memLevel;
  final int strategy;
  final int windowBits;
  final List<int>? dictionary;
  final bool raw;

  RawZLibFilter get _filter => .deflateFilter(
    gzip: gzip,
    level: level,
    windowBits: windowBits,
    memLevel: memLevel,
    strategy: strategy,
    dictionary: dictionary,
    raw: raw,
  );

  @override
  List<int> convert(List<int> bytes) => _filtered(_filter, bytes);

  @override
  ByteConversionSink startChunkedConversion(Sink<List<int>> sink) =>
      _FilterSink(_filter, sink);
}

/// Decompresses. Data that is damaged or ends early is a [FormatException].
final class ZLibDecoder({
  this.gzip = false,
  this.windowBits = ZLibOption.defaultWindowBits,
  this.dictionary,
  this.raw = false,
}) extends Converter<List<int>, List<int>> {
  this {
    _checkWindow(windowBits);
  }

  // These are as in [ZLibCodec].
  final bool gzip;
  final int windowBits;
  final List<int>? dictionary;
  final bool raw;

  RawZLibFilter get _filter => .inflateFilter(
    gzip: gzip,
    windowBits: windowBits,
    dictionary: dictionary,
    raw: raw,
  );

  @override
  List<int> convert(List<int> bytes) => _filtered(_filter, bytes);

  @override
  ByteConversionSink startChunkedConversion(Sink<List<int>> sink) =>
      _FilterSink(_filter, sink);
}

/// Converts data in parts.
abstract interface class RawZLibFilter {
  /// Compresses.
  factory deflateFilter({
    bool gzip = false,
    int level = ZLibOption.defaultLevel,
    int windowBits = ZLibOption.defaultWindowBits,
    int memLevel = ZLibOption.defaultMemLevel,
    int strategy = ZLibOption.strategyDefault,
    List<int>? dictionary,
    bool raw = false,
  }) {
    _checkOptions(level, windowBits, memLevel, strategy);
    return _CompressingFilter(
      Compressor(
        wrapper: raw
            ? .none
            : gzip
            ? .gzip
            : .zlib,
        level: level < 0 ? ZLibOption.defaultLevel : level,
        windowBits: windowBits,
        memoryLevel: memLevel,
        strategy: Strategy.values[strategy],
        dictionary: _dictionaryOf(dictionary),
      ),
    );
  }

  /// Decompresses.
  factory inflateFilter({
    bool gzip = false,
    int windowBits = ZLibOption.defaultWindowBits,
    List<int>? dictionary,
    bool raw = false,
  }) {
    _checkWindow(windowBits);
    return _DecompressingFilter(
      Decompressor(
        isRaw: raw,
        hasMore: gzip,
        windowBits: windowBits,
        dictionary: _dictionaryOf(dictionary),
      ),
    );
  }

  /// Takes the next [data] from [start] to [end], once [processed] has given
  /// all of the data before.
  void process(List<int> data, int start, int end);

  /// A part of the result, or null if there is none for now. With [flush], none
  /// is held back. With [end], no more data comes.
  List<int>? processed({bool flush = true, bool end = false});
}

Bytes? _dictionaryOf(List<int>? dictionary) {
  if (dictionary == null) return null;
  final (bytes, start) = _memoryOf(
    _bytesFrom(dictionary, 0, dictionary.length),
  );
  return Bytes(dictionary.length)..copy(0, bytes, start, dictionary.length);
}

final class _CompressingFilter(final Compressor _compressor)
    implements RawZLibFilter {
  @override
  void process(List<int> data, int start, int end) {
    RangeError.checkValidRange(start, end, data.length);
    final (bytes, from) = _memoryOf(_bytesFrom(data, start, end));
    _compressor.add(bytes, from, from + end - start);
  }

  @override
  List<int>? processed({bool flush = true, bool end = false}) {
    final part = _compressor.next(isComplete: flush, isLast: end);
    return part == null ? null : listOf(part, part.length) as Uint8List;
  }
}

final class _DecompressingFilter(final Decompressor _decompressor)
    implements RawZLibFilter {
  @override
  void process(List<int> data, int start, int end) {
    RangeError.checkValidRange(start, end, data.length);
    final (bytes, from) = _memoryOf(_bytesFrom(data, start, end));
    _decompressor.add(bytes, from, from + end - start);
  }

  @override
  List<int>? processed({bool flush = true, bool end = false}) {
    final part = _decompressor.next(isLast: end);
    return part == null ? null : listOf(part, part.length) as Uint8List;
  }
}

List<int> _filtered(RawZLibFilter filter, List<int> data) {
  final result = BytesBuilder(copy: false);
  _FilterSink(filter, _BuilderSink(result))
    ..add(data)
    ..close();
  return result.takeBytes();
}

final class _BuilderSink(final BytesBuilder _builder)
    implements Sink<List<int>> {
  @override
  void add(List<int> data) => _builder.add(data);

  @override
  void close() {}
}

final class _FilterSink(
  final RawZLibFilter _filter,
  final Sink<List<int>> _sink,
) extends ByteConversionSink {
  var _isClosed = false;

  /// Whether the data was damaged, which is told once.
  var _isDamaged = false;

  @override
  void add(List<int> data) => addSlice(data, 0, data.length, false);

  @override
  void addSlice(List<int> data, int start, int end, bool isLast) {
    if (_isClosed) throw StateError('The sink is closed');
    RangeError.checkValidRange(start, end, data.length);
    if (!_isDamaged) {
      _filter.process(data, start, end);
      _pass(isLast: false);
    }
    if (isLast) close();
  }

  void _pass({required bool isLast}) {
    while (true) {
      final List<int>? part;
      try {
        part = _filter.processed(flush: false, end: isLast);
      } on FormatException {
        _isDamaged = true;
        rethrow;
      }
      if (part == null) return;
      _sink.add(part);
    }
  }

  @override
  void close() {
    if (_isClosed) return;
    _isClosed = true;
    if (!_isDamaged) _pass(isLast: true);
    _sink.close();
  }
}
