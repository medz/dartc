import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Restores the signed, prelinked file produced by the release linker. All
/// pointer words remain in the native loader's format, including ASLR fixups.
Uint8List prelink(
  Uint8List core,
  Uint8List pool,
  Uint8List recipe, {
  required bool Function(Uint8List, Digest) verifies,
}) {
  final input = _Input(recipe);
  if (input.data.getUint32(0, .big) != 0x44504c49 || recipe[4] != 2) {
    throw const FormatException('Unknown dartc installation format.');
  }
  input.position = 5;
  final digest = Digest(input.take(32));
  final image = _Image(input);
  image.restore(core, pool, input);
  if (!verifies(image.file, digest)) {
    throw const FormatException(
      'The linked dartc library has the wrong digest.',
    );
  }
  return image.file;
}

final class _Input(final Uint8List bytes) {
  late final data = ByteData.sublistView(bytes);
  int position = 0;
  bool get atEnd => position == bytes.length;

  int unsigned() {
    var value = 0, shift = 0;
    while (true) {
      final b = bytes[position++];
      value |= (b & 127) << shift;
      if (b < 128) return value;
      shift += 7;
    }
  }

  int signed() {
    final bits = unsigned();
    return (bits >>> 1) ^ -(bits & 1);
  }

  Uint8List take(int size) {
    final start = position;
    position += size;
    return Uint8List.sublistView(bytes, start, position);
  }

  _Input stream() => _Input(take(unsigned()));
}

final class _Segment(final int file, final int address) {
  late int cursor = file;
  int next() => (cursor + 15) & ~15;
  int virtual(int at) => address + at - file;
}

final class _Deltas(final _Input input) {
  int previous = 0;
  int next() => previous += input.signed();
}

final class _Image(_Input header) {
  final Uint8List file;
  late final data = ByteData.sublistView(file);
  final bool mac;
  final Int64List symbols;
  final int sourceText, sourceTextAddress, text, textAddress, textBytes;
  final int sourceTable, sourceTableAddress;
  final _Segment constants, objects, writable;
  final int writableBytes,
      relocationKinds,
      tables,
      rela,
      relocationCount,
      refs,
      refsBytes;
  final _savedTables = <(int, Int32List)>[];

  this
    : file = Uint8List(header.unsigned()),
      mac = header.unsigned() != 0,
      symbols = Int64List(header.unsigned()),
      sourceText = header.unsigned(),
      sourceTextAddress = header.unsigned(),
      text = header.unsigned(),
      textAddress = header.unsigned(),
      textBytes = header.unsigned(),
      sourceTable = header.unsigned(),
      sourceTableAddress = header.unsigned(),
      constants = _Segment(header.unsigned(), header.unsigned()),
      objects = _Segment(header.unsigned(), header.unsigned()),
      writable = _Segment(header.unsigned(), header.unsigned()),
      writableBytes = header.unsigned(),
      relocationKinds = header.unsigned(),
      tables = header.unsigned(),
      rela = header.unsigned(),
      relocationCount = header.unsigned(),
      refs = header.unsigned(),
      refsBytes = header.unsigned();

  void restore(Uint8List core, Uint8List pool, _Input recipe) {
    final changes = recipe.stream(), words = recipe.stream();
    final literals = recipe.stream();
    final low = _Deltas(recipe.stream()), high = _Deltas(recipe.stream());
    final addresses = _Deltas(recipe.stream());
    final types = _Deltas(recipe.stream()), addends = _Deltas(recipe.stream());
    file.setRange(text, text + textBytes, core, sourceText);
    _restoreText(changes, words);
    var at = 0;
    while (!literals.atEnd) {
      at += literals.unsigned();
      final bytes = literals.take(literals.unsigned());
      file.setAll(at, bytes);
      at += bytes.length;
    }
    final original = ByteData.sublistView(core);
    for (var i = 0; i < symbols.length; i++) {
      final offset = original.getInt32(sourceTable + i * 4, .little);
      symbols[i] =
          offset + sourceTableAddress - sourceTextAddress + textAddress;
    }
    final source = _Input(pool);
    final records = <Uint8List>[];
    while (!source.atEnd) {
      records.add(source.take(source.unsigned()));
    }
    final rows = _Input(Uint8List.sublistView(pool, refs, refs + refsBytes));
    _restoreRows(rows, records, low, high);
    for (var i = 0, at = rela; i < relocationCount; i++, at += 24) {
      data
        ..setUint64(at, addresses.next(), .little)
        ..setUint64(at + 8, types.next(), .little)
        ..setUint64(at + 16, addends.next(), .little);
    }
  }

  void _restoreText(_Input sites, _Input changes) {
    var at = text;
    final previous = Int64List(relocationKinds);
    while (!sites.atEnd) {
      final site = sites.unsigned();
      at += site ~/ relocationKinds;
      final kind = site % relocationKinds;
      final change = previous[kind] += changes.signed();
      data.setUint32(at, data.getUint32(at, .little) + change, .little);
    }
  }

  void _restoreRows(
    _Input input,
    List<Uint8List> records,
    _Deltas low,
    _Deltas high,
  ) {
    final table = _Segment(tables, constants.virtual(tables));
    Uint8List record() => records[input.unsigned()];
    while (!input.atEnd) {
      final kind = input.unsigned(), symbol = input.unsigned();
      switch (kind) {
        case 0 || 1:
          final bytes = record(), mutable = input.unsigned() != 0;
          final region = kind == 1 ? constants : (mutable ? writable : objects);
          final at = region.next();
          symbols[symbol] = region.virtual(at);
          region.cursor = at + bytes.length;
          final end = mutable && kind == 0
              ? region.cursor.clamp(0, writable.file + writableBytes)
              : region.cursor;
          if (at < end) file.setRange(at, end, bytes);
          final count = input.unsigned();
          var word = at;
          for (var i = 0; i < count; i++) {
            word += input.unsigned();
            input.unsigned();
            input.unsigned();
            if (mac) {
              data
                ..setUint32(word, low.next(), .little)
                ..setUint32(word + 4, high.next(), .little);
            }
          }
        case 2:
          final at = table.next(), count = input.unsigned();
          symbols[symbol] = table.virtual(at);
          final ids = Int32List(count);
          for (var i = 0; i < count; i++) {
            ids[i] = input.unsigned();
          }
          _savedTables.add((at, ids));
          table.cursor = at + 4 * count;
        case 3:
          final at = constants.next(), count = input.unsigned();
          symbols[symbol] = constants.virtual(at);
          constants.cursor = at;
          for (var i = 0; i < count; i++) {
            final bytes = record();
            file.setAll(constants.cursor, bytes);
            constants.cursor += bytes.length;
          }
        case 4:
          final at = constants.next();
          symbols[symbol] = constants.virtual(at);
          final prefix = record();
          file.setAll(at, prefix);
          constants.cursor = _methods(
            at + prefix.length,
            _Input(record()),
            record(),
          );
        default:
          throw FormatException('Unknown dartc resource record $kind.');
      }
    }
    for (final (at, ids) in _savedTables) {
      final address = table.virtual(at);
      for (var i = 0; i < ids.length; i++) {
        data.setInt32(at + 4 * i, symbols[ids[i]] - address, .little);
      }
    }
  }

  int _methods(int at, _Input directory, Uint8List instructions) {
    var ip = 0;
    void write(int value) {
      data.setUint32(at, value, .little);
      at += 4;
    }

    final count = directory.unsigned();
    for (var i = 0; i < count; i++) {
      final registers = directory.unsigned(), blocks = directory.unsigned();
      write(registers);
      write(blocks);
      write(directory.unsigned());
      write(directory.unsigned());
      write(0);
      write(28 + blocks * 8);
      write(directory.unsigned());
      final bytes = directory.unsigned();
      var pc = 0, register = 0;
      write(pc);
      write(register);
      for (var block = 1; block < blocks; block++) {
        write(pc += directory.unsigned());
        write(register += directory.unsigned());
      }
      file.setRange(at, at + bytes, instructions, ip);
      ip += bytes;
      at += bytes;
    }
    return at;
  }
}
