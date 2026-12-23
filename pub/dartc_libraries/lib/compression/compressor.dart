part of 'compression.dart';

/// Compresses in the format of zlib or gzip, or without either.
final class Compressor({
  required final Wrapper _wrapper,
  required final int _level,
  required final int _windowBits,
  required int memoryLevel,
  required Strategy strategy,
  required final Bytes? _dictionary,
}) {
  final _deflater = _Deflater(_level, _windowBits, memoryLevel, strategy);
  late var _sum = _wrapper == .zlib ? 1 : 0;
  var _size = 0;
  var _isStarted = false;
  var _isOver = false;

  void _start() {
    _isStarted = true;
    final writer = _deflater.writer;
    final dictionary = _wrapper == .gzip ? null : _dictionary;
    switch (_wrapper) {
      case .none:
        break;
      case .zlib:
        const deflate = 8;
        final effort = switch (_level) {
          < 2 => 0,
          < 6 => 1,
          6 => 2,
          _ => 3,
        };
        final method = _windowBits - 8 << 4 | deflate;
        var flags = effort << 6 | (dictionary == null ? 0 : 0x20);
        // Both bytes together are a multiple of 31.
        flags += 31 - (method << 8 | flags) % 31;
        writer
          ..write(method, 8)
          ..write(flags, 8);
        if (dictionary != null) {
          _writeBigEndian(adler32(1, dictionary, 0, dictionary.length));
        }
      case .gzip:
        // No flags and no time. The last two bytes tell the effort and that the
        // system is of the family of Unix.
        final effort = _level == 9
            ? 2
            : _level == 1
            ? 4
            : 0;
        for (final byte in [0x1f, 0x8b, 8, 0, 0, 0, 0, 0, effort, 3]) {
          writer.write(byte, 8);
        }
    }
    if (dictionary != null) _deflater.setDictionary(dictionary);
  }

  void _writeBigEndian(int word) {
    for (var shift = 24; shift >= 0; shift -= 8) {
      _deflater.writer.write(word >> shift & 0xff, 8);
    }
  }

  /// Goes on with [input] from [start] to [end].
  void add(Bytes input, int start, int end) {
    if (!_isStarted) _start();
    switch (_wrapper) {
      case .none:
        break;
      case .zlib:
        _sum = adler32(_sum, input, start, end);
      case .gzip:
        _sum = crc32(_sum, input, start, end);
    }
    _size += end - start;
    if (end > start) _isWaiting = true;
    _deflater.add(input, start, end);
  }

  /// The next part of the result, or null if there is none for now. With
  /// [isComplete], the parts so far have all the data so far. With [isLast],
  /// they end the format.
  Bytes? next({required bool isComplete, required bool isLast}) {
    if (_isOver) return null;
    if (!_isStarted) _start();
    final writer = _deflater.writer;
    if (isLast) {
      _isOver = true;
      _deflater.finish(isLast: true);
      writer.align();
      switch (_wrapper) {
        case .none:
          break;
        case .zlib:
          _writeBigEndian(_sum);
        case .gzip:
          for (final word in [_sum, _size]) {
            writer
              ..write(word & 0xffff, 16)
              ..write(word >> 16 & 0xffff, 16);
          }
      }
    } else if (isComplete && _isWaiting) {
      _isWaiting = false;
      _deflater.finish(isLast: false);
      // An empty block fills the last byte.
      writer.writeStored(_deflater._data, 0, 0, isLast: false);
    }
    return writer.take();
  }

  /// Whether there is data since the last complete part.
  var _isWaiting = false;
}
