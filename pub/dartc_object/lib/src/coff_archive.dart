part of '../coff.dart';

/// A library of one [object] file called [name] that has [symbols].
Uint8List writeCoffArchive(
  Uint8List object,
  String name,
  Iterable<String> symbols,
) => writeCommonArchive([
  (name: name, bytes: object, symbols: symbols),
], forWindows: true);

/// The library with which linkers bind programs to the functions [exports] of
/// the DLL called [name].
Uint8List writeImportLibrary(
  CoffMachine machine,
  String name,
  Iterable<String> exports,
) => _ImportLibrary(machine, name).write(exports);

/// Linkers join the sections of all members by their names into the import
/// tables of the program. The first three members hold the entry of the DLL
/// and what ends the tables. Each function is only named, and linkers make the
/// code and the slots for it.
final class _ImportLibrary(final CoffMachine machine, final String name) {
  late final _base = name.contains('.')
      ? name.substring(0, name.lastIndexOf('.'))
      : name;
  late final _entry = '__IMPORT_DESCRIPTOR_$_base';
  late final _thunks = '\x7f${_base}_NULL_THUNK_DATA';
  static const _lastEntry = '__NULL_IMPORT_DESCRIPTOR';
  static const _entryBytes = 20;

  Uint8List write(Iterable<String> exports) => writeCommonArchive([
    (name: name, bytes: _descriptor(), symbols: [_entry]),
    (
      name: name,
      bytes: _zeroes({r'.idata$3': _entryBytes}, _lastEntry),
      symbols: const [_lastEntry],
    ),
    (
      name: name,
      bytes: _zeroes({r'.idata$5': 8, r'.idata$4': 8}, _thunks),
      symbols: [_thunks],
    ),
    for (final function in exports)
      (
        name: name,
        bytes: _function(function),
        symbols: [function, '__imp_$function'],
      ),
  ], forWindows: true);

  Uint8List _descriptor() {
    final file = ByteWriter(.little)
      ..bytes(utf8.encode(name))
      ..u8(0)
      ..align(2);
    final symbols = CoffSymbols()
      ..add(_entry, section: 1, value: 0, isExternal: true)
      ..add(r'.idata$2', section: 1, value: 0, isSection: true);
    final fileName = symbols.add(r'.idata$6', section: 2, value: 0);
    final lookup = symbols.add(
      r'.idata$4',
      section: 0,
      value: 0,
      isSection: true,
    );
    final addresses = symbols.add(
      r'.idata$5',
      section: 0,
      value: 0,
      isSection: true,
    );
    symbols
      ..add(_lastEntry, section: 0, value: 0, isExternal: true)
      ..add(_thunks, section: 0, value: 0, isExternal: true);
    final relocations = ByteWriter(.little);
    for (final (at, symbol) in [(0, lookup), (12, fileName), (16, addresses)]) {
      relocations
        ..u32(at)
        ..u32(symbol)
        ..u16(machine.imageRelative);
    }
    return _object(
      {r'.idata$2': Uint8List(_entryBytes), r'.idata$6': file.finish()},
      symbols,
      relocations.finish(),
    );
  }

  Uint8List _zeroes(Map<String, int> sections, String symbol) => _object(
    {
      for (final MapEntry(:key, :value) in sections.entries)
        key: Uint8List(value),
    },
    CoffSymbols()..add(symbol, section: 1, value: 0, isExternal: true),
    Uint8List(0),
  );

  /// An object with [relocations] of its first section.
  Uint8List _object(
    Map<String, Uint8List> sections,
    CoffSymbols symbols,
    Uint8List relocations,
  ) {
    final start =
        CoffHeaders.fileBytes + sections.length * CoffHeaders.sectionBytes;
    final headers = ByteWriter(.little), body = ByteWriter(.little);
    final relocationsAt = sections.values.fold(start, (at, b) => at + b.length);
    var count = relocations.length ~/ CoffHeaders.relocationBytes;
    sections.forEach((name, bytes) {
      writeCoffSection(
        headers,
        name,
        .data,
        fileBytes: bytes.length,
        fileAt: start + body.length,
        relocationsAt: count == 0 ? 0 : relocationsAt,
        relocations: count,
        alignment: name.endsWith('6')
            ? 2
            : bytes.length == 8
            ? 8
            : 4,
      );
      count = 0;
      body.bytes(bytes);
    });
    body.bytes(relocations);
    final out = ByteWriter(.little);
    writeCoffHeader(
      out,
      machine,
      sections: sections.length,
      symbolsAt: start + body.length,
      symbols: symbols.length,
    );
    return (out
          ..bytes(headers.finish())
          ..bytes(body.finish())
          ..bytes(symbols.finish()))
        .finish();
  }

  /// The short form of an import: code, found by its own name.
  Uint8List _function(String function) {
    const byName = 1 << 2;
    final names = ByteWriter(.little);
    for (final text in [function, name]) {
      names
        ..bytes(utf8.encode(text))
        ..u8(0);
    }
    return (ByteWriter(.little)
          ..u16(0)
          ..u16(0xffff)
          ..u16(0)
          ..u16(machine.number)
          ..u32(0)
          ..u32(names.length)
          ..u16(0)
          ..u16(byName)
          ..bytes(names.finish()))
        .finish();
  }
}
