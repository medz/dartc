import 'dart:typed_data';

import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/lir.dart';

const pageBytes = 16384, guardBytes = 65536;
int pageAlign(int value, int alignment) => (value + alignment - 1) & -alignment;
void writeUint(BytesBuilder out, int v) {
  while (v >= 128) {
    out.addByte(128 | (v & 127));
    v >>>= 7;
  }
  out.addByte(v);
}

final class PageSymbol(final String name, final int at, final int bytes);

/// The address space the native linker reserves after its private loader data.
final class PageImage(
  final EmittedCode code,
  final List<PageSymbol> symbols,
  final int readOnlyEnd,
  final Uint8List bytes,
  final List<Uint8List> fixups,
);

extension PageImageFields on PageImage {
  int get sealedPages => readOnlyEnd ~/ pageBytes;
  int get pages => bytes.length ~/ pageBytes;
}

PageImage makePageImage(EmittedCode code) {
  final symbols = <PageSymbol>[], offsets = <String, int>{};
  var next = 0;
  void reserve(String name, int size) {
    next = pageAlign(next, 16);
    symbols.add(PageSymbol(name, next, size));
    offsets[name] = next;
    next += size;
  }

  for (final e in code.constants.entries) {
    if (e.key != buildIdSymbol) reserve(e.key, e.value.length);
  }
  for (final e in code.objects.entries) {
    if (!e.value.writable) reserve(e.key, e.value.bytes.length);
  }
  for (final e in code.tables.entries) {
    reserve(e.key, 4 * e.value.length);
  }
  final readOnlyEnd = pageAlign(next, 16);
  next = readOnlyEnd + guardBytes;
  for (final e in code.objects.entries) {
    if (e.value.writable) reserve(e.key, e.value.bytes.length);
  }
  final bytes = Uint8List(pageAlign(next, pageBytes)),
      data = ByteData.sublistView(bytes);
  final fix = List.generate(bytes.length ~/ pageBytes, (_) => <(int, int)>[]);
  void patch(int at, int kind) =>
      fix[at ~/ pageBytes].add((at % pageBytes, kind));
  for (final s in symbols) {
    if (code.tables[s.name] case final functions?) {
      for (final (i, n) in functions.indexed) {
        final destination = code.functions[n] ?? offsets[n]!;
        data.setUint32(s.at + 4 * i, destination - s.at, Endian.little);
        if (code.functions.containsKey(n)) patch(s.at + 4 * i, 3);
      }
      continue;
    }
    final object = code.objects[s.name];
    final value = object?.bytes ?? code.constants[s.name]!;
    bytes.setRange(s.at, s.at + value.length, value);
    if (object == null) continue;
    for (final e in object.references.entries) {
      final key = e.value,
          at = s.at + e.key,
          target = code.functions[key] ?? offsets[key]!;
      data.setUint64(at, target + (object.addends[e.key] ?? 0), Endian.little);
      patch(at, code.functions.containsKey(key) ? 0 : 1);
    }
  }
  return PageImage(code, symbols, readOnlyEnd, bytes, [
    for (final rows in fix) _fixups(rows),
  ]);
}

Uint8List _fixups(List<(int, int)> rows) {
  rows.sort((a, b) => a.$1.compareTo(b.$1));
  final out = BytesBuilder(copy: false);
  var last = 0, i = 0;
  while (i < rows.length) {
    final (offset, kind) = rows[i];
    final step = kind < 3 ? 8 : 4;
    var stop = i + 1;
    while (stop < rows.length &&
        rows[stop] == (offset + (stop - i) * step, kind)) {
      stop++;
    }
    writeUint(out, ((offset - last) << 3) | kind);
    writeUint(out, stop - i);
    last = offset;
    i = stop;
  }
  return out.takeBytes();
}
