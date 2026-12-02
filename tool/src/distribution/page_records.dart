import 'dart:typed_data';

import 'page_image.dart';

typedef _Range = ({int start, int end, int kind, int width});

/// Keeps block offsets and SSA register numbers in independent delta streams.
/// The restored bytes are the exact layout the native interpreter reads.
List<List<Uint8List>> pageRecords(PageImage image) {
  final engine = image.symbols.singleWhere((s) => s.name == '.coldEngine');
  final raw = ByteData.sublistView(image.bytes);
  final count = raw.getUint32(engine.at + 4, Endian.little);
  final bodies = {
    for (var i = 0; i < count; i++)
      engine.at + raw.getUint32(engine.at + 16 + 4 * i, Endian.little),
  }.toList()..sort();
  final ranges = <_Range>[];
  for (final at in bodies) {
    final blocks = raw.getUint32(at + 4, Endian.little);
    const width = 4;
    final directory = at + 28;
    ranges.add((start: at, end: directory, kind: 1, width: 4));
    ranges.add((
      start: directory,
      end: directory + 2 * width * blocks,
      kind: 2,
      width: width,
    ));
  }
  var next = 0;
  return List.generate(image.pages, (i) {
    final start = i * pageBytes, end = start + pageBytes;
    while (next < ranges.length && ranges[next].end <= start) {
      next++;
    }
    final sink = _Streams(image.bytes, raw);
    var pos = start;
    for (var j = next; j < ranges.length && ranges[j].start < end; j++) {
      final r = ranges[j],
          first = r.start > start ? r.start : start,
          last = r.end < end ? r.end : end;
      sink.literal(pos, first);
      if (r.kind == 2) {
        sink.directory(r.start, first, last, r.width);
      } else if (r.start == first && r.end == last) {
        sink.head(first);
      } else {
        sink.literal(first, last);
      }
      pos = last;
    }
    sink.literal(pos, end);
    final fix = image.fixups[i];
    final patches = Uint8List(2 + fix.length)..setRange(2, 2 + fix.length, fix);
    ByteData.sublistView(patches).setUint16(0, fix.length, Endian.little);
    return [for (final s in sink.columns) s.takeBytes(), patches];
  });
}

final class _Streams(final Uint8List bytes, final ByteData data) {
  final columns = List.generate(5, (_) => BytesBuilder(copy: false));
  void literal(int first, int last) {
    if (first == last) return;
    writeUint(columns[0], (last - first) << 3);
    columns[4].add(Uint8List.sublistView(bytes, first, last));
  }

  void head(int start) {
    writeUint(columns[0], 1);
    for (final i in [0, 4, 8, 12, 24]) {
      writeUint(columns[1], data.getUint32(start + i, Endian.little));
    }
  }

  void directory(int base, int start, int end, int width) {
    final pair = 2 * width;
    final aligned = base + pageAlign(start - base, pair),
        first = aligned < end ? aligned : end;
    final last = base + ((end - base) & -pair);
    literal(start, first);
    if (last <= first) {
      literal(first, end);
      return;
    }
    final n = (last - first) ~/ pair, kind = 2;
    writeUint(columns[0], (n << 3) | kind);
    var previous = 0, register = 0;
    for (var p = first; p < last; p += pair) {
      final pc = data.getUint32(p, Endian.little),
          r = data.getUint32(p + width, Endian.little);
      writeUint(columns[2], pc - previous);
      previous = pc;
      writeUint(columns[3], r - register);
      register = r;
    }
    literal(last, end);
  }
}
