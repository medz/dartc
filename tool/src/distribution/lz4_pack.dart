import 'dart:typed_data';

/// Encodes one LZ4 block. Only the resident startup and mutable groups use it.
Uint8List packStartup(Uint8List bytes) {
  final chains = _Matches(ByteData.sublistView(bytes));
  final out = BytesBuilder(copy: false);
  var anchor = 0, at = 0;
  final end = bytes.length - 5;
  while (at + 12 <= bytes.length) {
    final min = at > 65535 ? at - 65535 : 0;
    var previous = chains.first(at), best = 0, distance = 0;
    while (previous >= min) {
      if (bytes[previous + best] == bytes[at + best] &&
          chains.input.getUint32(at, Endian.little) ==
              chains.input.getUint32(previous, Endian.little)) {
        var n = 4;
        while (at + n < end && bytes[at + n] == bytes[previous + n]) {
          n++;
        }
        if (n > best) {
          best = n;
          distance = at - previous;
        }
        if (at + best == end) break;
      }
      previous = chains.earlier(previous);
    }
    chains.add(at);
    if (best < 4) {
      at++;
      continue;
    }
    final literal = at - anchor, match = best - 4;
    out.addByte((literal < 15 ? literal : 15) << 4 | (match < 15 ? match : 15));
    if (literal >= 15) _length(out, literal - 15);
    out.add(Uint8List.sublistView(bytes, anchor, at));
    out.addByte(distance & 255);
    out.addByte(distance >>> 8);
    if (match >= 15) _length(out, match - 15);
    final next = at + best;
    for (++at; at < next; at++) {
      chains.add(at);
    }
    anchor = at;
  }
  final literal = bytes.length - anchor;
  out.addByte((literal < 15 ? literal : 15) << 4);
  if (literal >= 15) _length(out, literal - 15);
  out.add(Uint8List.sublistView(bytes, anchor));
  return out.takeBytes();
}

final class _Matches(final ByteData input) {
  final _head = Int32List(65536)..fillRange(0, 65536, -1);
  final _links = Int32List(65536);

  int _key(int at) =>
      (input.getUint32(at, Endian.little) * 2654435761 >>> 16) & 65535;
  int first(int at) => _head[_key(at)];
  int earlier(int at) => _links[at & 65535];

  void add(int at) {
    final key = _key(at);
    _links[at & 65535] = _head[key];
    _head[key] = at;
  }
}

void _length(BytesBuilder out, int n) {
  while (n >= 255) {
    out.addByte(255);
    n -= 255;
  }
  out.addByte(n);
}
