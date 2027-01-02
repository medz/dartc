part of '../dartc_windows.dart';

const _pageBytes = 4096, _blockBytes = 512;

/// A section of the file: its parts by where they start in it, and the bytes
/// that it takes in memory.
final class _Section(final String name, final CoffUse use) {
  final _starts = <String, int>{};
  var alignment = 16;
  var memoryBytes = 0;
  late final int fileBytes, fileAt, address;

  void place(String part, int bytes, [int boundary = 16]) {
    alignment = max(alignment, boundary);
    final at = aligned(memoryBytes, boundary);
    _starts[part] = at;
    memoryBytes = at + bytes;
  }

  int operator [](String part) => address + _starts[part]!;

  int offsetOf(String part) => fileAt + _starts[part]!;
}

final class _PeImage(
  final NativeObject code,
  final CoffMachine machine, {
  final String? entry,
  final String? library,
  required final bool namesFunctions,
}) {
  /// An import takes one jump through its slot.
  late final _stubBytes = switch (machine) {
    .x64 => 6,
    .arm64 => arm64StubBytes,
  };
  static const _optionalBytes = 240, _directories = 16;
  static const _headerAt = 64;

  // Where images start unless the system chooses otherwise, as it does.
  static const _programBase = 0x140000000, _libraryBase = 0x180000000;

  late final _imports = _Imports(code.externals);
  late final _exports = _Exports(library, code.exports.keys);

  // The system looks for a function of the image in this table alone, so the
  // functions of overlays are there before their code is.
  late final _unwinding = CoffUnwinding([
    ...code.text.frames,
    for (final overlay in code.overlays) ...overlay.code.text.frames,
  ], machine);
  late final _backedBytes = code.initializedBytes(inPlace: true);
  int get _base => library == null ? _programBase : _libraryBase;

  late final _pointers = [
    for (final (section, part, data) in [
      (_constants, 'objects', code.readOnly),
      (_data, 'data', code.data),
    ])
      for (final MapEntry(key: at, value: target) in data.pointers.entries)
        (section: section, part: part, at: at, target: target),
  ];

  late final _text = _Section('.text', .code)
    ..place(
      'text',
      code.text.bytes.length,
      max(machine.textAlignment, max(code.alignment, code.text.alignment)),
    )
    ..place('stubs', code.externals.length * _stubBytes, 4);

  late final _constants = _Section('.rdata', .constants)
    ..place('slots', _imports.slots * 8, 8)
    ..place('objects', code.readOnly.bytes.length, code.readOnly.alignment)
    ..place('constants', code.constants.bytes.length, code.constants.alignment)
    ..place('imports', _imports.bytes, 8)
    ..place('exports', _exports.bytes, 4)
    ..place('entries', _unwinding.entries.length, 4)
    ..place(
      'functions',
      _unwinding.functions.length * machine.functionBytes,
      4,
    );

  late final _data = _Section('.data', .data)
    ..place('data', code.data.memoryBytes, code.data.alignment);

  /// The addresses of these, in order.
  late final _places = [for (final p in _pointers) p.section[p.part] + p.at]
    ..sort();

  /// The addresses that change with the base of the image, in blocks for each
  /// page.
  late final _relocations = _Section('.reloc', .loading);

  late final List<_Section> _sections = _place();

  late final int _headerBytes, _imageBytes;

  late final _addresses = {
    ...code.addresses(
      textAt: _text['text'],
      stubsAt: _text['stubs'],
      stubBytes: _stubBytes,
      constantsAt: _constants['constants'],
      objectsAt: _constants['objects'],
      dataAt: _data['data'],
    ),
    imageStart: 0,
    for (final MapEntry(:key, :value) in _imports.numbers.entries)
      if (isInputImport(key)) importSlot(key): _constants['slots'] + value * 8,
  };

  List<_Section> _place() {
    final loaded = [
      for (final section in [_text, _constants, _data])
        if (section.memoryBytes != 0) section,
    ];
    final count = loaded.length + (_pointers.isEmpty ? 0 : 1);
    _headerBytes = aligned(
      _headerAt +
          4 +
          CoffHeaders.fileBytes +
          _optionalBytes +
          count * CoffHeaders.sectionBytes,
      _blockBytes,
    );
    var address = _pageBytes, at = _headerBytes;
    void settle(_Section section, int bytes) {
      section
        ..address = address
        ..fileAt = at
        ..fileBytes = aligned(bytes, _blockBytes);
      address = aligned(address + section.memoryBytes, _pageBytes);
      at += section.fileBytes;
    }

    // An empty one has a place for the symbols of what it could hold.
    for (final section in [_text, _constants, _data]) {
      if (section.alignment > _pageBytes) {
        throw ImageError('Cannot align a section to ${section.alignment}.');
      }
      settle(section, section == _data ? _backedBytes : section.memoryBytes);
    }
    if (_pointers.isNotEmpty) {
      _relocations.place('blocks', _relocationBlocks.length);
      settle(_relocations, _relocationBlocks.length);
      loaded.add(_relocations);
    }
    _imageBytes = address;
    return loaded;
  }

  late final _relocationBlocks = () {
    const word = 10;
    final pages = <int, List<int>>{};
    for (final at in _places) {
      (pages[at & -_pageBytes] ??= []).add(word << 12 | at % _pageBytes);
    }
    final out = ByteWriter(.little);
    pages.forEach((page, entries) {
      out
        ..u32(page)
        ..u32(8 + aligned(entries.length, 2) * 2);
      entries.forEach(out.u16);
      out.align(4);
    });
    return out.finish();
  }();

  ByteImage build() {
    final sections = _sections;
    final end = sections.last.fileAt + sections.last.fileBytes;
    final names = namesFunctions ? _symbols() : null;
    final table = names?.finish() ?? Uint8List(0);
    return ByteImage.layout(end + table.length, [
      (0, [_headers(end, names?.length ?? 0)]),
      (_text.offsetOf('text'), code.textChunks(_addresses, _text['text'])),
      (_text.offsetOf('stubs'), [_stubs()]),
      if (_constants.memoryBytes != 0) ..._constantParts(),
      if (_backedBytes != 0) (_data.fileAt, [_initialData()]),
      if (_pointers.isNotEmpty) (_relocations.fileAt, [_relocationBlocks]),
      (end, [table]),
    ]);
  }

  CoffSymbols _symbols() {
    final symbols = CoffSymbols();
    for (final name in code.functionNames) {
      symbols.add(
        name,
        section: 1,
        value: _addresses[name]! - _text.address,
        isFunction: true,
      );
    }
    return symbols;
  }

  Uint8List _stubs() {
    final out = ByteWriter(.little);
    for (final (i, name) in code.externals.indexed) {
      final at = _text['stubs'] + i * _stubBytes;
      final slot = _constants['slots'] + _imports.numbers[name]! * 8;
      switch (machine) {
        // JMP [RIP + distance].
        case .x64:
          out
            ..u16(0x25ff)
            ..u32(slot - at - _stubBytes);
        case .arm64:
          out.bytes(arm64Stubs([name], at, slot));
      }
    }
    return out.finish();
  }

  Iterable<ByteSection> _constantParts() sync* {
    ByteSection part(String name, Uint8List bytes) =>
        (_constants.offsetOf(name), [bytes]);
    yield part('slots', _imports.lookup(_constants['imports']));
    yield part('objects', _pointing(code.readOnly));
    yield (_constants.offsetOf('constants'), code.constantChunks(_addresses));
    yield part(
      'imports',
      _imports.tables(_constants['imports'], _constants['slots']),
    );
    yield part(
      'exports',
      _exports.table(
        _constants['exports'],
        (name) => _addresses[code.exports[name]]!,
      ),
    );
    yield part('entries', _unwinding.entries);
    final functions = ByteWriter(.little);
    final bases = [
      for (final _ in code.text.frames) _text['text'],
      for (final Overlay(:space, :at, :code) in code.overlays)
        for (final _ in code.text.frames) _addresses[space]! + at,
    ];
    for (final (i, CodeEntry(:start, :end, :entry, :described))
        in _unwinding.functions.indexed) {
      functions.u32(bases[i] + start);
      if (end != null) functions.u32(bases[i] + end);
      functions.u32(switch (described) {
        null => _constants['entries'] + entry,
        FrameEntry(symbol: null, :final packed) => packed,
        FrameEntry(:final symbol?) => symbolAddress(_addresses, symbol),
      });
    }
    yield part('functions', functions.finish());
  }

  Uint8List _initialData() =>
      Uint8List.sublistView(_pointing(code.data), 0, _backedBytes);

  /// The bytes of [data] with the addresses that hold at the usual base.
  Uint8List _pointing(DataSection data) {
    if (data.pointers.isEmpty && data.differences.isEmpty) return data.bytes;
    final bytes = ByteImage(
      code.distanceChunks(data, _addresses),
      data.bytes.length,
    ).bytes;
    final words = ByteData.sublistView(bytes);
    data.pointers.forEach((at, target) {
      words.setUint64(at, _base + symbolAddress(_addresses, target), .little);
    });
    return bytes;
  }

  Uint8List _headers(int symbolsAt, int symbols) {
    const executable = 0x2, anyAddress = 0x20, isLibrary = 0x2000;
    final out = ByteWriter(.little)
      ..text('MZ', 60)
      ..u32(_headerAt)
      ..text('PE', 4);
    writeCoffHeader(
      out,
      machine,
      sections: _sections.length,
      symbolsAt: symbols == 0 ? 0 : symbolsAt,
      symbols: symbols,
      // Equal programs have equal files, and other ones other stamps.
      stamp: ByteData.sublistView(code.buildId).getUint32(0, .little),
      optionalBytes: _optionalBytes,
      flags: executable | anyAddress | (library == null ? 0 : isLibrary),
    );
    _optionalHeader(out);
    for (final section in _sections) {
      writeCoffSection(
        out,
        section.name,
        section.use,
        memoryBytes: section.memoryBytes,
        address: section.address,
        fileBytes: section.fileBytes,
        fileAt: section.fileBytes == 0 ? 0 : section.fileAt,
      );
    }
    return out.finish();
  }

  void _optionalHeader(ByteWriter out) {
    const wide = 0x20b, console = 3, anyBase = 0x60, noExecute = 0x100;
    const manySessions = 0x8000;
    int bytesOf(CoffUse use) => _sections
        .where((s) => s.use == use)
        .fold(0, (sum, s) => sum + s.fileBytes);
    out
      ..u16(wide)
      ..u16(0)
      ..u32(bytesOf(.code))
      ..u32(bytesOf(.constants) + bytesOf(.data) + bytesOf(.loading))
      ..u32(0)
      ..u32(entry == null ? 0 : symbolAddress(_addresses, entry!))
      ..u32(_text.address)
      ..u64(_base)
      ..u32(_pageBytes)
      ..u32(_blockBytes);
    // Windows 8 is the first that can wait on an address. From 6.3 on, the
    // loader refuses images without a cookie for the C runtime.
    const system = 6 | 2 << 16, image = 0;
    [system, image, system].forEach(out.u32);
    out
      ..u32(0)
      ..u32(_imageBytes)
      ..u32(_headerBytes)
      ..u32(0)
      ..u16(console)
      ..u16(anyBase | noExecute | (library == null ? manySessions : 0))
      ..u64(_stackBytes)
      ..u64(_pageBytes)
      ..u64(1 << 20)
      ..u64(_pageBytes)
      ..u32(0)
      ..u32(_directories);
    final tables = _tables();
    for (var i = 0; i < _directories; i++) {
      final (address, bytes) = tables[i] ?? (0, 0);
      out
        ..u32(bytes == 0 ? 0 : address)
        ..u32(bytes);
    }
  }

  // The main thread gets as much as on the other systems.
  static const _stackBytes = 8 << 20;

  Map<int, (int, int)> _tables() => {
    if (_constants.memoryBytes != 0) ...{
      0: (_constants['exports'], _exports.bytes),
      1: (_constants['imports'], _imports.directoryBytes),
      3: (
        _constants['functions'],
        _unwinding.functions.length * machine.functionBytes,
      ),
      12: (_constants['slots'], _imports.slots * 8),
    },
    if (_addresses[_configuration] case final at?)
      10: (at, _configurationBytes),
    if (_pointers.isNotEmpty)
      5: (_relocations.address, _relocations.memoryBytes),
  };
}
