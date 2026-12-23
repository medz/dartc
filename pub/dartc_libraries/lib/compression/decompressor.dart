part of 'compression.dart';

enum _Section() {
  start,
  header,
  data,
  trailer,
  next,
  over,
}

/// Decompresses zlib or gzip, whichever it finds, or data without either.
final class Decompressor({
  required final bool _isRaw,

  /// Whether data after the end is decompressed too.
  required final bool _hasMore,
  required final int _windowBits,
  final Bytes? _dictionary,
}) {
  final _reader = _BitReader();
  late final _inflater = _Inflater(_reader);

  var _section = _Section.start;
  var _isGzip = false;
  var _sum = 0;

  /// The size of the result modulo 2^32.
  var _size = 0;

  /// Goes on with [input] from [start] to [end], once [next] gave null.
  void add(Bytes input, int start, int end) => _reader.feed(input, start, end);

  /// The next part of the result, or null if there is none without more input.
  /// If [isLast], no more comes, which must not cut the data off.
  Bytes? next({required bool isLast}) {
    while (_advance()) {
      final part = _inflater.take();
      if (part.length == 0) continue;
      _count(part);
      return part;
    }
    // No data at all is cut nowhere, and gives nothing.
    final isBetween =
        _section == .over ||
        _section == .next ||
        _section == .start && _reader.isEmpty;
    if (isLast && !isBetween) {
      throw const FormatException('Compressed data ends too early');
    }
    return null;
  }

  void _count(Bytes part) {
    if (_isRaw) return;
    _size = _size + part.length & 0xffffffff;
    _sum = _isGzip
        ? crc32(_sum, part, 0, part.length)
        : adler32(_sum, part, 0, part.length);
  }

  /// Goes on until there may be something to take. False without more input.
  bool _advance() {
    while (true) {
      switch (_section) {
        case .start:
          if (_isRaw) {
            if (_reader.isEmpty) return false;
            _startData(_windowBits, _dictionary);
          } else {
            if (!_reader.has(16)) return false;
            _isGzip = _reader.peek(16) == 0x8b1f;
            if (_isGzip) _header = _GzipHeader();
            _section = .header;
          }
        case .header:
          if (!(_isGzip ? _header!.read(_reader) : _readZlibHeader())) {
            return false;
          }
          if (_isGzip) _startData(_mostBits, null);
        case .data:
          final stop = _inflater.run();
          if (stop == .isDone) {
            _section = .trailer;
          } else if (stop == .needsInput && _inflater._at == _inflater._given) {
            return false;
          }
          return true;
        case .trailer:
          if (!_readTrailer()) return false;
        case .next:
          // Anything but another member is no part of the data.
          if (!_reader.has(16)) return false;
          _section = _reader.peek(16) == 0x8b1f ? .start : .over;
        case .over:
          return false;
      }
    }
  }

  static const _mostBits = 15;

  void _startData(int windowBits, Bytes? dictionary) {
    _inflater.start(windowBits, dictionary);
    _sum = _isGzip ? 0 : 1;
    _size = 0;
    _section = .data;
  }

  _GzipHeader? _header;

  bool _readZlibHeader() {
    const deflate = 8;
    if (!_reader.has(16)) return false;
    final header = _reader.peek(16);
    final method = header & 0xff;
    final flags = header >> 8;
    if ((method << 8 | flags) % 31 != 0 || method & 15 != deflate) {
      throw const FormatException('Neither zlib nor gzip');
    }
    final bits = (method >> 4) + 8;
    if (bits > _windowBits) {
      throw const FormatException('The window of the data is too large');
    }
    final needsDictionary = flags & 0x20 != 0;
    if (needsDictionary) {
      if (!_reader.has(48)) return false;
      _reader.take(16);
      final sum = _bigEndian(32);
      final dictionary = _dictionary;
      if (dictionary == null ||
          adler32(1, dictionary, 0, dictionary.length) != sum) {
        throw const FormatException('The data needs another dictionary');
      }
      _startData(bits, dictionary);
    } else {
      _reader.take(16);
      _startData(bits, null);
    }
    return true;
  }

  int _bigEndian(int bits) {
    var result = 0;
    for (var i = 0; i < bits; i += 8) {
      result = result << 8 | _reader.take(8);
    }
    return result;
  }

  bool _readTrailer() {
    if (_isRaw) {
      _section = .over;
      return true;
    }
    _reader.align();
    if (!_reader.has(_isGzip ? 64 : 32)) return false;
    if (_isGzip) {
      final sum = _reader.take(32);
      if (sum != _sum || _reader.take(32) != _size) {
        throw const FormatException('Decompressed data has the wrong checksum');
      }
      _section = _hasMore ? .next : .over;
    } else {
      if (_bigEndian(32) != _sum) {
        throw const FormatException('Decompressed data has the wrong checksum');
      }
      _section = .over;
    }
    return true;
  }
}

/// The header of a member, which is read byte by byte.
/// [RFC 1952, 2.3](https://www.rfc-editor.org/rfc/rfc1952#page-5)
final class _GzipHeader() {
  static const _hasSum = 2;
  static const _hasExtra = 4;
  static const _hasName = 8;
  static const _hasComment = 16;
  static const _reserved = 0xe0;

  /// The place in the fixed part, or how many of the parts after it are read.
  var _place = 0;
  var _flags = 0;

  /// What the current part has so far, and how many bytes are left of it.
  var _value = 0;
  var _left = 0;
  var _sum = 0;
  final _byte = Bytes(1);

  static const _fixedSize = 10;

  /// False if there is not enough input.
  bool read(_BitReader reader) {
    while (_skipAbsent()) {
      if (!reader.has(8)) return false;
      final byte = reader.take(8);
      if (_place != _sumSize) {
        _byte.set8(0, byte);
        _sum = crc32(_sum, _byte, 0, 1);
      }
      switch (_place) {
        case < _fixedSize:
          _readFixed(byte);
          _place++;
        case _extraSize || _sumSize:
          // Two bytes, the lower first.
          _value |= byte << 8 * _left++;
          if (_left < 2) continue;
          if (_place == _extraSize) {
            _left = _value;
          } else {
            _left = 0;
            if (_value != _sum & 0xffff) {
              throw const FormatException('Wrong checksum of a gzip header');
            }
          }
          _value = 0;
          _place++;
        case _extra:
          if (--_left == 0) _place++;
        case _:
          // Text up to a zero.
          if (byte == 0) _place++;
      }
    }
    return true;
  }

  static const _extraSize = _fixedSize;
  static const _extra = _extraSize + 1;
  static const _name = _extra + 1;
  static const _comment = _name + 1;
  static const _sumSize = _comment + 1;
  static const _end = _sumSize + 1;

  void _readFixed(int byte) {
    const deflate = 8;
    if (_place == 2 && byte != deflate) {
      throw const FormatException('Unknown compression of gzip data');
    }
    if (_place == 3) {
      if (byte & _reserved != 0) {
        throw const FormatException('Unknown flags of gzip data');
      }
      _flags = byte;
    }
  }

  /// Goes to the next part that is there. False at the end.
  bool _skipAbsent() {
    while (true) {
      final isThere = switch (_place) {
        < _fixedSize => true,
        _extraSize => _flags & _hasExtra != 0,
        _extra => _left > 0,
        _name => _flags & _hasName != 0,
        _comment => _flags & _hasComment != 0,
        _sumSize => _flags & _hasSum != 0,
        _ => false,
      };
      if (isThere) return true;
      if (_place == _end) return false;
      _place++;
    }
  }
}
