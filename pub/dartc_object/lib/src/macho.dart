part of '../dartc_object.dart';

// Kinds of relocations.
const _unsigned = 0,
    _subtractor = 1,
    _branch = 2,
    _page = 3,
    _pageOffset = 4,
    _addend = 10;

/// A section of an object file.
final class _Section(
  final String name,
  final String segment,
  final Uint8List bytes,
  final int alignment,
  final Map<String, int> symbols, {
  final int flags = 0,
  final DataSection? data,
}) {
  final relocations = ByteWriter(.little);
  int address = 0, offset = 0, relocationOffset = 0;

  int get relocationCount => relocations.length ~/ 8;

  void relocate(
    int at,
    int symbol,
    int kind, {
    required int length,
    bool isRelative = false,
    bool isExternal = true,
  }) => relocations
    ..u32(at)
    ..u32(
      symbol |
          (isRelative ? 1 : 0) << 24 |
          length << 25 |
          (isExternal ? 1 : 0) << 27 |
          kind << 28,
    );
}

/// Only references that survive local branch binding need local symbols.
Uint8List writeMachoObject(NativeObject code) {
  code.checkPageOffsets();
  return _ObjectWriter(code).write();
}

/// Objects and linked images target the same macOS ABI on every build host.
void writeMachoBuildVersion(ByteWriter out) => out
  ..u32(0x32) // LC_BUILD_VERSION.
  ..u32(24)
  ..u32(1) // PLATFORM_MACOS.
  ..u32(11 << 16) // Minimum system.
  ..u32(27 << 16 | 3 << 8) // Target SDK.
  ..u32(0);

final class _ObjectWriter(final NativeObject code) {
  late final _references = [
    for (final r in code.text.relocations)
      if (r.kind != .call26 || !code.text.symbols.containsKey(r.symbol)) r,
  ]..sort((a, b) => b.offset.compareTo(a.offset));

  late final _text = _Section(
    '__text',
    '__TEXT',
    Uint8List(code.text.bytes.length + code.taken.length * 4)
      ..setAll(0, code.text.bytes),
    code.alignment,
    {
      for (final r in _references) r.symbol: ?code.text.symbols[r.symbol],
      for (final d in code.constants.differences)
        d.target: ?code.text.symbols[d.target],
      for (final section in [code.readOnly, code.data])
        for (final name in section.pointers.values)
          name: ?code.text.symbols[name],
      for (final MapEntry(key: name, value: index) in code.taken.entries)
        _stub(name): code.text.bytes.length + index * 4,
    },
    flags: 0x80000400,
  );

  late final _sections = [
    _text,
    for (final (name, segment, section) in [
      ('__const', '__TEXT', code.constants),
      ('__const', '__DATA', code.readOnly),
      ('__data', '__DATA', code.data),
    ])
      if (section.offsets.isNotEmpty)
        _Section(
          name,
          segment,
          section.contents,
          section.alignment,
          section.offsets,
          data: section,
        ),
  ];

  /// The symbols, local ones first and undefined ones last.
  late final List<MachoSymbol> _symbols = _findSymbols();
  late final _numbers = {
    for (final (i, symbol) in _symbols.indexed) symbol.name: i,
  };

  static String _stub(String name) => '.stub.$name';

  /// What local symbols are called, which linkers leave out.
  String _local(String name) => 'l.$name';

  List<MachoSymbol> _findSymbols() {
    MachoSymbol symbol(
      String name,
      int section,
      int address, {
      bool isExternal = false,
    }) => (
      name: name,
      section: section,
      address: address,
      isExternal: isExternal,
    );
    return [
      for (final (i, section) in _sections.indexed)
        for (final MapEntry(key: name, value: offset)
            in section.symbols.entries)
          symbol(_local(name), i + 1, section.address + offset),
      for (final MapEntry(key: name, value: function) in code.exports.entries)
        symbol('_$name', 1, code.text.symbols[function]!, isExternal: true),
      for (final name in code.externals)
        symbol('_$name', 0, 0, isExternal: true),
    ];
  }

  int _number(String name) =>
      _numbers[_local(name)] ??
      _numbers['_$name'] ??
      (throw ImageError('No symbol $name.'));

  void _place(int headerBytes) {
    var address = 0;
    for (final section in _sections) {
      address = aligned(address, section.alignment);
      section
        ..address = address
        ..offset = headerBytes + address;
      address += section.bytes.length;
    }
  }

  void _addRelocations() {
    // Linkers expect what comes last first.
    final words = ByteData.sublistView(_text.bytes);
    for (final r in code.text.relocations) {
      if (r.kind != .call26) continue;
      if (code.text.symbols[r.symbol] case final at?) {
        bindArm64Branch(words, r.offset, at + r.addend, r.symbol);
      }
    }
    for (final Relocation(:offset, :kind, :symbol, :addend) in _references) {
      final isTaken = !kind.isCall && code.taken.containsKey(symbol);
      final number = isTaken ? _number(_stub(symbol)) : _number(symbol);
      if (addend != 0) {
        if (addend < -0x800000 || addend > 0x7fffff) {
          throw ImageError(
            'Mach-O relocation addend is out of range: $addend.',
          );
        }
        _text.relocate(
          offset,
          addend & 0xffffff,
          _addend,
          length: 2,
          isExternal: false,
        );
      }
      _text.relocate(
        offset,
        number,
        switch (kind) {
          .call26 => _branch,
          .page21 => _page,
          .pageOffset12 => _pageOffset,
          _ => throw ImageError('No relocation for ${kind.name}.'),
        },
        length: 2,
        isRelative: kind != .pageOffset12,
      );
    }
    for (final (i, name) in code.taken.keys.indexed) {
      final at = code.text.bytes.length + i * 4;
      words.setUint32(at, 0x14000000, .little);
      _text.relocate(at, _number(name), _branch, length: 2, isRelative: true);
    }
  }

  void _dataRelocations() {
    for (final section in _sections.skip(1)) {
      final data = section.data!;
      for (final (:offset, :base, :target) in data.differences) {
        section
          ..relocate(offset, _number(base), _subtractor, length: 2)
          ..relocate(offset, _number(target), _unsigned, length: 2);
      }
      data.pointers.forEach((at, target) {
        section.relocate(at, _number(target), _unsigned, length: 3);
      });
    }
  }

  Uint8List write() {
    final commandBytes = 72 + 80 * _sections.length + 24 + 24 + 80;
    _place(aligned(32 + commandBytes, code.alignment));
    _addRelocations();
    _dataRelocations();
    final last = _sections.last;
    final contentBytes = last.address + last.bytes.length;
    var at = (_sections.first.offset + contentBytes + 7) & ~7;
    for (final section in _sections) {
      section.relocationOffset = at;
      at += section.relocations.length;
    }
    final (:symbols, :names) = encodeSymbols(_symbols);
    final out = ByteWriter(.little)
      ..u32(0xfeedfacf)
      ..u32(0x0100000c) // ARM64.
      ..u32(0)
      ..u32(1) // An object.
      ..u32(4)
      ..u32(commandBytes)
      ..u32(0)
      ..u32(0);
    _writeSegment(out, contentBytes);
    _writeTables(out, symbolOffset: at, namesBytes: names.length);
    for (final section in _sections) {
      out
        ..zeros(section.offset - out.length)
        ..bytes(section.bytes);
    }
    out.align(8);
    for (final section in _sections) {
      out.bytes(section.relocations.finish());
    }
    out
      ..bytes(symbols)
      ..bytes(names);
    return out.finish();
  }

  void _writeSegment(ByteWriter out, int bytes) {
    out
      ..u32(0x19) // LC_SEGMENT_64, without a name.
      ..u32(72 + 80 * _sections.length)
      ..zeros(16)
      ..u64(0)
      ..u64(bytes)
      ..u64(_sections.first.offset)
      ..u64(bytes)
      ..u32(7)
      ..u32(7)
      ..u32(_sections.length)
      ..u32(0);
    for (final section in _sections) {
      out
        ..text(section.name, 16)
        ..text(section.segment, 16)
        ..u64(section.address)
        ..u64(section.bytes.length)
        ..u32(section.offset)
        ..u32(section.alignment.bitLength - 1)
        ..u32(section.relocationCount == 0 ? 0 : section.relocationOffset)
        ..u32(section.relocationCount)
        ..u32(section.flags)
        ..zeros(12);
    }
  }

  void _writeTables(
    ByteWriter out, {
    required int symbolOffset,
    required int namesBytes,
  }) {
    final external = code.exports.length, undefined = code.externals.length;
    final local = _symbols.length - external - undefined;
    writeMachoBuildVersion(out);
    out
      ..u32(0x2) // LC_SYMTAB.
      ..u32(24)
      ..u32(symbolOffset)
      ..u32(_symbols.length)
      ..u32(symbolOffset + _symbols.length * symbolBytes)
      ..u32(namesBytes)
      ..u32(0xb) // LC_DYSYMTAB.
      ..u32(80)
      ..u32(0)
      ..u32(local)
      ..u32(local)
      ..u32(external)
      ..u32(local + external)
      ..u32(undefined)
      ..zeros(48);
  }
}
