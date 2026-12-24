part of 'compression.dart';

/// Adler-32 of [bytes] from [start] to [end] after data with the sum
/// [adler]. The sum of nothing is 1.
int adler32(int adler, Bytes bytes, int start, int end) {
  const base = 65521;
  // The most steps before a sum of 32 bits overflows. 64 bits hold more.
  const steps = 1 << 20;
  var a = adler & 0xffff;
  var b = adler >> 16;
  for (var at = start; at < end;) {
    final stop = min(end, at + steps);
    for (; at + 8 <= stop; at += 8) {
      var word = bytes.getInt64(at);
      b += 8 * a;
      for (var weight = 8; weight > 0; weight--) {
        final byte = word & 0xff;
        a += byte;
        b += weight * byte;
        word >>>= 8;
      }
    }
    for (; at < stop; at++) {
      a += bytes.getUint8(at);
      b += a;
    }
    a %= base;
    b %= base;
  }
  return b << 16 | a;
}

/// Eight tables: that at `i` is for a byte with `i` bytes after it.
final Bytes _crcTables = () {
  const polynomial = 0xedb88320;
  final tables = Bytes(_crcTablesSize);
  for (var i = 0; i < 256; i++) {
    var crc = i;
    for (var bit = 0; bit < 8; bit++) {
      crc = crc & 1 == 0 ? crc >> 1 : crc >> 1 ^ polynomial;
    }
    tables.set32(i * 4, crc);
  }
  for (var i = 256; i < 8 * 256; i++) {
    final before = tables.getUint32((i - 256) * 4);
    tables.set32(i * 4, before >> 8 ^ tables.getUint32((before & 0xff) * 4));
  }
  return tables;
}();

/// As [_crcTables], with 24 more bytes after each.
final Bytes _farCrcTables = () {
  final near = _crcTables;
  final tables = Bytes(_crcTablesSize);
  for (var at = 0; at < tables.length; at += 4) {
    var crc = near.getUint32(at);
    for (var word = 0; word < 3; word++) {
      crc = _crcOf(near, crc);
    }
    tables.set32(at, crc);
  }
  return tables;
}();

const _crcTablesSize = 8 * 256 * 4;

/// What the eight bytes of [word] add to the sum behind them. No table waits for
/// more than two others.
int _crcOf(Bytes tables, int word) =>
    (tables.getUint32(0x1c00 + (word & 0xff) * 4) ^
        tables.getUint32(0x1800 + (word >>> 8 & 0xff) * 4) ^
        (tables.getUint32(0x1400 + (word >>> 16 & 0xff) * 4) ^
            tables.getUint32(0x1000 + (word >>> 24 & 0xff) * 4))) ^
    (tables.getUint32(0xc00 + (word >>> 32 & 0xff) * 4) ^
        tables.getUint32(0x800 + (word >>> 40 & 0xff) * 4) ^
        (tables.getUint32(0x400 + (word >>> 48 & 0xff) * 4) ^
            tables.getUint32((word >>> 56) * 4)));

/// CRC-32 of [bytes] from [start] to [end] after data with the sum [crc]. The
/// sum of nothing is 0.
int crc32(int crc, Bytes bytes, int start, int end) {
  final tables = _crcTables;
  var sum = crc ^ 0xffffffff;
  var at = start;
  if (at + 64 <= end) {
    // Each of four words goes on 32 bytes further, so none waits for another.
    final far = _farCrcTables;
    var second = 0, third = 0, fourth = 0;
    do {
      sum = _crcOf(far, bytes.getInt64(at) ^ sum);
      second = _crcOf(far, bytes.getInt64(at + 8) ^ second);
      third = _crcOf(far, bytes.getInt64(at + 16) ^ third);
      fourth = _crcOf(far, bytes.getInt64(at + 24) ^ fourth);
      at += 32;
    } while (at + 64 <= end);
    sum = _crcOf(tables, bytes.getInt64(at) ^ sum) ^ second;
    sum = _crcOf(tables, bytes.getInt64(at + 8) ^ sum) ^ third;
    sum = _crcOf(tables, bytes.getInt64(at + 16) ^ sum) ^ fourth;
    sum = _crcOf(tables, bytes.getInt64(at + 24) ^ sum);
    at += 32;
  }
  for (; at + 8 <= end; at += 8) {
    sum = _crcOf(tables, bytes.getInt64(at) ^ sum);
  }
  for (; at < end; at++) {
    sum = sum >> 8 ^ tables.getUint32((sum & 0xff ^ bytes.getUint8(at)) * 4);
  }
  return sum ^ 0xffffffff;
}
