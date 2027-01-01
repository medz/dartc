part of '../dartc_object.dart';

// Kinds of relocations. X86_64_RELOC_SIGNED shares its number with
// ARM64_RELOC_SUBTRACTOR.
const _unsigned = 0,
    _signedDisplacement = 1,
    _branch = 2,
    _page = 3,
    _pageOffset = 4,
    _addend = 10;

/// The processors of Mach-O files, with the unit of memory protection and of
/// signatures, and the jump to a function whose address an object takes.
enum MachoMachine(
  final int type,
  final int subtype, {

  /// The least alignment of an object's code.
  required final int textAlignment,
  required final int pageBits,
  required final List<int> jump,
  required final int jumpOffset,
  required final int subtractor,
}) {
  arm64(
    0x0100000c,
    0,
    textAlignment: 4,
    pageBits: 14,
    jump: [0, 0, 0, 0x14],
    jumpOffset: 0,
    subtractor: 1,
  ),
  x64(
    0x01000007,
    3, // Every x86-64 processor.
    textAlignment: x64Block,
    pageBits: 12,
    jump: [0xe9, 0, 0, 0, 0],
    jumpOffset: 1,
    subtractor: 5,
  );

  int get pageBytes => 1 << pageBits;
  int pageAlign(int value) => aligned(value, pageBytes);
}

/// The systems of Mach-O files, by their numbers in `<mach-o/loader.h>`, with
/// the first version that the code runs on.
enum MachoPlatform(final int number, final int minimum) {
  macos(1, 11),
  ios(2, 13),

  // Its first version for ARM64.
  iosSimulator(7, 14),
}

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
Uint8List writeMachoObject(
  NativeObject code,
  MachoMachine machine,
  MachoPlatform platform,
) {
  code.checkPageOffsets();
  return _ObjectWriter(code, machine, platform).write();
}

/// The same on every build host.
void writeMachoBuildVersion(ByteWriter out, MachoPlatform platform) => out
  ..u32(0x32) // LC_BUILD_VERSION.
  ..u32(24)
  ..u32(platform.number)
  ..u32(platform.minimum << 16)
  ..u32(27 << 16 | 3 << 8) // Target SDK.
  ..u32(0);

final class _ObjectWriter(
  final NativeObject code,
  final MachoMachine machine,
  final MachoPlatform platform,
) {
  late final _references = [
    for (final r in code.text.relocations)
      if (!r.kind.isCall || !code.text.symbols.containsKey(r.symbol)) r,
  ]..sort((a, b) => b.offset.compareTo(a.offset));

  late final _text = _Section(
    '__text',
    '__TEXT',
    (BytesBuilder(copy: false)
          ..add(code.text.bytes)
          ..add([for (final _ in code.taken.keys) ...machine.jump]))
        .takeBytes(),
    max(machine.textAlignment, max(code.alignment, code.text.alignment)),
    {
      for (final r in _references) r.symbol: ?code.text.symbols[r.symbol],
      for (final d in code.constants.differences)
        d.target: ?code.text.symbols[d.target],
      for (final section in [code.readOnly, code.data])
        for (final name in section.pointers.values)
          name: ?code.text.symbols[name],
      for (final MapEntry(key: name, value: index) in code.taken.entries)
        _stub(name): _stubAt(index),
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
  int _stubAt(int index) =>
      code.text.bytes.length + index * machine.jump.length;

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
    for (final Relocation(:offset, :kind, :symbol, :addend)
        in code.text.relocations) {
      if (!kind.isCall) continue;
      if (code.text.symbols[symbol] case final at?) {
        if (kind == .call26) {
          bindArm64Branch(words, offset, at + addend, symbol);
        } else {
          words.setInt32(offset, at + addend - (offset + 4), .little);
        }
      }
    }
    for (final Relocation(:offset, :kind, :symbol, :addend) in _references) {
      final isTaken = !kind.isCall && code.taken.containsKey(symbol);
      final number = isTaken ? _number(_stub(symbol)) : _number(symbol);
      if (kind == .relative32) {
        // The linker counts from the end of the displacement as well.
        words.setInt32(offset, addend, .little);
      } else if (addend != 0) {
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
          .call26 || .call32 => _branch,
          .page21 => _page,
          .pageOffset12 => _pageOffset,
          .relative32 => _signedDisplacement,
          .inImage => throw StateError(symbol),
        },
        length: 2,
        isRelative: kind != .pageOffset12,
      );
    }
    for (final (i, name) in code.taken.keys.indexed) {
      final at = _stubAt(i) + machine.jumpOffset;
      _text.relocate(at, _number(name), _branch, length: 2, isRelative: true);
    }
  }

  void _dataRelocations() {
    for (final section in _sections.skip(1)) {
      final data = section.data!;
      for (final (:offset, :base, :target) in data.differences) {
        section
          ..relocate(offset, _number(base), machine.subtractor, length: 2)
          ..relocate(offset, _number(target), _unsigned, length: 2);
      }
      data.pointers.forEach((at, target) {
        section.relocate(at, _number(target), _unsigned, length: 3);
      });
    }
  }

  Uint8List write() {
    final commandBytes = 72 + 80 * _sections.length + 24 + 24 + 80;
    _place(aligned(32 + commandBytes, _text.alignment));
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
      ..u32(machine.type)
      ..u32(machine.subtype)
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
    writeMachoBuildVersion(out, platform);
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
