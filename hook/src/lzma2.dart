// Raw LZMA2 with the release encoder's lc=3, lp=0, pb=2. The output is also
// its dictionary. The caller supplies 14700 bytes of work memory.
import 'memory.dart';

const _match = 0, _rep = 48, _rep0 = 60, _rep1 = 72, _rep2 = 84, _short = 96;
const _length = 144,
    _repeat = 466,
    _slot = 788,
    _dist = 1044,
    _align = 1158,
    _literal = 1174;
const _models = _literal + 8 * 768;

/// Aligned bytes occupied by the range decoder and probability tables.
const decoderWorkspaceBytes = (64 + _models * 2 + 7) & ~7;

void _normalize(int s) {
  final r = load32(s + 16);
  if (r >= 1 << 24) return;
  final p = load64(s);
  int b = 0;
  if (p < load64(s + 8)) {
    b = load8(p);
    store64(s, p + 1);
  } else {
    store32(s + 44, 1);
  }
  store32(s + 16, r << 8);
  store32(s + 20, load32(s + 20) << 8 | b);
}

int _bit(int s, int model) {
  _normalize(s);
  final a = s + 64 + 2 * model,
      p = load16(a),
      r = load32(s + 16),
      v = load32(s + 20),
      bound = (r >>> 11) * p;
  if (v < bound) {
    store16(a, p + ((2048 - p) >>> 5));
    store32(s + 16, bound);
    return 0;
  }
  store16(a, p - (p >>> 5));
  store32(s + 16, r - bound);
  store32(s + 20, v - bound);
  return 1;
}

int _tree(int s, int model, int bits) {
  var t = 1, scale = 1;
  for (var i = 0; i < bits; i++) {
    t = t * 2 + _bit(s, model + t);
    scale *= 2;
  }
  return t - scale;
}

int _reverse(int s, int model, int bits) {
  var t = 1, v = 0, b = 1;
  for (var i = 0; i < bits; i++) {
    final x = _bit(s, model + t);
    t = t * 2 + x;
    v += x * b;
    b *= 2;
  }
  return v;
}

int _lengthAt(int s, int model, int pos) {
  if (_bit(s, model) == 0) return 2 + _tree(s, model + 2 + 8 * pos, 3);
  if (_bit(s, model + 1) == 0) return 10 + _tree(s, model + 34 + 8 * pos, 3);
  return 18 + _tree(s, model + 66, 8);
}

int _distance(int s, int length) {
  final n = _tree(s, _slot + 64 * (length < 5 ? length - 2 : 3), 6);
  if (n < 4) return n + 1;
  final bits = (n >>> 1) - 1;
  var base = 2 + (n & 1);
  for (var i = 0; i < bits; i++) {
    base *= 2;
  }
  if (n < 14) return base + _reverse(s, _dist + base - n - 1, bits) + 1;
  var direct = 0;
  for (var i = 4; i < bits; i++) {
    _normalize(s);
    final r = load32(s + 16) >>> 1, v = load32(s + 20);
    store32(s + 16, r);
    direct *= 2;
    if (v >= r) {
      store32(s + 20, v - r);
      direct++;
    }
  }
  return base + 16 * direct + _reverse(s, _align, 4) + 1;
}

int _lit(int s, int table, int match) {
  var t = 1;
  if (match >= 0) {
    while (t < 256) {
      final b = (match >>> 7) & 1;
      match <<= 1;
      final found = _bit(s, table + 256 + (b << 8) + t);
      t = 2 * t + found;
      if (found != b) break;
    }
  }
  while (t < 256) {
    t = t * 2 + _bit(s, table + t);
  }
  return t - 256;
}

void _reset(int s) {
  for (var i = 0; i < _models; i++) {
    store16(s + 64 + i * 2, 1024);
  }
  store32(s + 24, 0);
  for (var i = 28; i <= 40; i += 4) {
    store32(s + i, 1);
  }
}

int _chunk(int s, int begin, int out, int limit) {
  var state = load32(s + 24),
      d0 = load32(s + 28),
      d1 = load32(s + 32),
      d2 = load32(s + 36),
      d3 = load32(s + 40);
  while (out < limit) {
    final pos = (out - begin) & 3;
    if (_bit(s, _match + 4 * state + pos) == 0) {
      final prev = out == begin ? 0 : load8(out - 1);
      final table = _literal + (prev >>> 5) * 768;
      if (state >= 7 && d0 > out - begin) return 0;
      final byte = _lit(s, table, state < 7 ? -1 : load8(out - d0));
      store8(out, byte);
      out++;
      state = state < 4
          ? 0
          : state < 10
          ? state - 3
          : state - 6;
      continue;
    }
    int count;
    if (_bit(s, _rep + state) == 0) {
      count = _lengthAt(s, _length, pos);
      d3 = d2;
      d2 = d1;
      d1 = d0;
      d0 = _distance(s, count);
      state = state < 7 ? 7 : 10;
    } else {
      var short = false;
      if (_bit(s, _rep0 + state) == 0) {
        short = _bit(s, _short + 4 * state + pos) == 0;
      } else {
        int distance;
        if (_bit(s, _rep1 + state) == 0) {
          distance = d1;
        } else {
          if (_bit(s, _rep2 + state) == 0) {
            distance = d2;
          } else {
            distance = d3;
            d3 = d2;
          }
          d2 = d1;
        }
        d1 = d0;
        d0 = distance;
      }
      if (short) {
        count = 1;
        state = state < 7 ? 9 : 11;
      } else {
        count = _lengthAt(s, _repeat, pos);
        state = state < 7 ? 8 : 11;
      }
    }
    if (d0 > out - begin || count > limit - out) return 0;
    for (var i = 0; i < count; i++) {
      store8(out, load8(out - d0));
      out++;
    }
  }
  store32(s + 24, state);
  store32(s + 28, d0);
  store32(s + 32, d1);
  store32(s + 36, d2);
  store32(s + 40, d3);
  _normalize(s);
  return load32(s + 44) == 0 &&
          load64(s) == load64(s + 8) &&
          load32(s + 20) == 0
      ? 1
      : 0;
}

int lzDecode(int input, int inputEnd, int out, int outEnd, int s) {
  var p = input,
      dictionary = out,
      needDictionary = true,
      needState = true,
      properties = false;
  while (p < inputEnd) {
    final h = load8(p++);
    if (h == 0) return p == inputEnd && out == outEnd ? 1 : 0;
    if (h < 128 && h != 1 && h != 2) return 0;
    if (inputEnd - p < 2) return 0;
    var n = (load8(p) << 8) + load8(p + 1) + 1;
    p += 2;
    if (h == 1 || h >= 224) {
      dictionary = out;
      needDictionary = false;
      properties = false;
      needState = true;
    }
    if (needDictionary) return 0;
    if (h < 128) {
      if (n > inputEnd - p || n > outEnd - out) return 0;
      for (var i = 0; i < n; i++) {
        store8(out + i, load8(p + i));
      }
      out += n;
      p += n;
      continue;
    }
    n += (h & 31) << 16;
    if (n > outEnd - out || inputEnd - p < 2) return 0;
    final packed = (load8(p) << 8) + load8(p + 1) + 1;
    p += 2;
    if (h >= 192) {
      if (p >= inputEnd || load8(p++) != 93) return 0;
      properties = true;
    }
    if (!properties) return 0;
    if (h >= 160) {
      _reset(s);
      needState = false;
    }
    if (needState || packed < 5 || packed > inputEnd - p || load8(p) != 0) {
      return 0;
    }
    final end = p + packed;
    store32(s + 16, 0xffffffff);
    store32(
      s + 20,
      (load8(p + 1) << 24) |
          (load8(p + 2) << 16) |
          (load8(p + 3) << 8) |
          load8(p + 4),
    );
    store64(s, p + 5);
    store64(s + 8, end);
    store32(s + 44, 0);
    if (_chunk(s, dictionary, out, out + n) == 0) return 0;
    out += n;
    p = end;
  }
  return 0;
}
