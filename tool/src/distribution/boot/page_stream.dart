import 'memory.dart' as m;

// The caller supplies its code and data bases in the first two words of
// scratch. The remaining words hold the six stream cursors and their bounds.
const _lengths = 16, _streams = 24, _ends = _streams + 48;

int _unsigned(int cursor) {
  var address = m.load64(cursor), value = 0, scale = 1;
  while (true) {
    final next = m.load8(address++);
    value |= (next & 127) * scale;
    if (next < 128) break;
    scale *= 128;
  }
  m.store64(cursor, address);
  return value;
}

void _copy(int dst, int src, int length) {
  while (length >= 8) {
    m.store64(dst, m.load64(src));
    dst += 8;
    src += 8;
    length -= 8;
  }
  while (length-- > 0) {
    m.store8(dst++, m.load8(src++));
  }
}

int _restore(int state, int out) {
  final stream = state + _streams, end = m.load64(state + _ends);
  while (m.load64(stream) < end) {
    final value = _unsigned(stream), kind = value & 7, count = value >>> 3;
    if (kind == 0) {
      final at = m.load64(stream + 32);
      _copy(out, at, count);
      out += count;
      m.store64(stream + 32, at + count);
    } else if (kind == 1) {
      var blocks = 0;
      for (var field = 0; field < 5; field++) {
        final v = _unsigned(stream + 8);
        if (field == 1) blocks = v;
        if (field == 4) {
          m.store32(out, 0);
          m.store32(out + 4, 28 + 8 * blocks);
          out += 8;
        }
        m.store32(out, v);
        out += 4;
      }
    } else {
      var previous = 0, register = 0;
      for (var block = 0; block < count; block++) {
        previous += _unsigned(stream + 16);
        register += _unsigned(stream + 24);
        m.store32(out, previous);
        m.store32(out + 4, register);
        out += 8;
      }
    }
  }
  return out;
}

bool _patch(int state, int page) {
  final cursor = state + _streams + 40, end = m.load64(state + _ends + 40);
  m.store64(cursor, m.load64(cursor) + 2);
  final text = m.load64(state), data = m.load64(state + 8);
  while (m.load64(cursor) < end) {
    final encoded = _unsigned(cursor),
        count = _unsigned(cursor),
        kind = encoded & 7;
    page += encoded >>> 3;
    if (kind < 2) {
      final base = kind == 0 ? text : data;
      for (var i = 0; i < count; i++) {
        final at = page + 8 * i;
        m.store64(at, m.load64(at) + base);
      }
    } else if (kind == 3) {
      for (var i = 0; i < count; i++) {
        final at = page + 4 * i;
        m.store32(at, m.load32(at) + text - data);
      }
    } else {
      return false;
    }
  }
  return m.load64(cursor) == end;
}

/// A zero end restores pages at their recorded offsets during startup. For a
/// live process, build a contiguous mapping before publishing any of its pages.
int lzDecode(int input, int inputEnd, int output, int outEnd, int state) {
  final count = m.load32(input), lengths = input + 4 + 2 * count;
  if (outEnd != 0 && outEnd - output != count << 14) return 0;
  var start = inputEnd;
  for (var column = 5; column >= 0; column--) {
    start -= m.load32(lengths + 4 * column);
    m.store64(state + _streams + 8 * column, start);
  }
  m.store64(state + _lengths, lengths + 24);
  for (var page = 0; page < count; page++) {
    for (var column = 0; column < 6; column++) {
      final at = m.load64(state + _streams + 8 * column);
      m.store64(state + _ends + 8 * column, at + _unsigned(state + _lengths));
    }
    final id = outEnd == 0 ? m.load16(input + 4 + 2 * page) : page;
    final dest = output + (id << 14);
    if (_restore(state, dest) != dest + 16384 || !_patch(state, dest)) {
      return 0;
    }
  }
  return m.load64(state + _lengths) == start ? 1 : 0;
}
