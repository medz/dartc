/// Links ELF images, and provides what a program asks of the Linux kernel.
library;

import 'dart:math' show max;
import 'dart:typed_data';

import 'package:dartc_aarch64/assembler.dart' show Arm64Assembler, Condition;
import 'package:dartc_aarch64/dartc_aarch64.dart'
    show arm64Stubs, arm64StubBytes;
import 'package:dartc_ir/lir.dart' show AccessWidth;
import 'package:dartc_isa/dartc_isa.dart' show CodeLabel;
import 'package:dartc_linker/dartc_linker.dart';
import 'package:dartc_object/bytes.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart'
    show
        Memory,
        WideVectors,
        X64Assembler,
        X64Condition,
        x64StubBytes,
        x64Stubs;

part 'src/start.dart';
part 'src/providers.dart';
part 'src/elf_base_fixups.dart';
part 'src/elf_headers.dart';
part 'src/elf_layout.dart';
part 'src/elf_machine.dart';
part 'src/glibc.dart';
part 'src/memory.dart';
part 'src/platform.dart';
part 'src/standalone.dart';
part 'src/syscalls.dart';

/// Builds a Linux library that programs load as [name].
Uint8List linkElfLibrary(
  NativeObject code,
  ElfMachine machine,
  CLibrary libraries, {
  required String name,
  bool namesFunctions = false,
}) => _ElfImage(
  code,
  machine,
  libraries,
  name: name,
  namesFunctions: namesFunctions,
).build().bytes;

final class _ElfImage(
  final NativeObject code,
  final ElfMachine machine,
  final CLibrary libraries, {
  final String? entry,
  final _Entry? initialization,
  final String? name,
  final bool namesFunctions = false,
  final int threadBytes = 0,

  /// Whether the file has all variables and each address as the loader knows it.
  final bool isPlain = false,
}) {
  final names = ElfNames();

  late final constants = code.constants;
  late final constObjects = code.readOnly;
  late final data = code.data;
  bool get _standalone => entry != null && _imported.isEmpty;
  bool get _interpreted => entry != null && !_standalone;

  /// Without a loader the entry sets up the words of the thread.
  bool get _hasThreadSegment => threadBytes != 0 && !_standalone;

  /// A separate zero-fill section costs its header and name. RELA
  /// supplies the pointer values, even for slots outside the file. Without a
  /// loader the file has them.
  late final backedBytes = () {
    final bytes = data.bytes.length;
    if (isPlain) return bytes;
    const overhead = ElfHeaders.sectionBytes + 8;
    if (bytes < 16 + overhead) return bytes;
    final end = code.initializedBytes(inPlace: _standalone);
    final extent = end == 0 ? 16 : aligned(end, 16);
    return bytes - extent >= overhead ? extent : bytes;
  }();

  // The object has already removed local definitions. A name passed to
  // dlsym is data, regardless of which handle the caller uses.
  late final _libraries = libraries.providers([
    ..._imported.map(importedName),
    ...code.copies.map(importedName),
  ], machine).toList();

  late final _imported = code.externals;
  late final _exported = code.exports.keys.toList();

  /// The variables of glibc that lie in this image, by each of their names.
  late final _copied = [
    for (final symbol in code.copies)
      for (final name in linuxVariables[importedName(symbol)]!.names)
        (name: name, symbol: symbol),
  ];

  /// The names of the loader's symbols, in their order.
  late final _loaded = [
    ..._imported.map(importedName),
    ..._exported,
    for (final (:name, symbol: _) in _copied) name,
  ];

  late final _versions = _Versions(
    _imported,
    (name) => libraries.providers([name], machine).single,
    names,
    machine: machine,
    symbols: _loaded.length,
  );
  late final _fixups = [
    for (final section in [constObjects, data])
      for (final MapEntry(key: offset, value: target)
          in section.pointers.entries)
        (writable: section == data, offset: offset, target: target),
  ];

  late final ({_ElfLayout layout, _ElfBaseFixups? packed}) _image = () {
    final fallback = _layout(null);
    final packed =
        !_interpreted ||
            isPlain ||
            fallback.data.address + data.memoryBytes >= 1 << 32
        ? null
        : _ElfBaseFixups.pack(
            _fixups,
            imports: code.importNumbers,
            backedBytes: backedBytes,
            stubBytes: machine.resolverBytes,
            alignment: code.alignment,
          );
    if (packed == null) {
      return (layout: fallback, packed: null);
    }
    final proposed = _layout(
      packed,
      pageResidues: machine == ElfMachine.x64 ? fallback : null,
    );
    // The resolver uses signed RIP displacements or ADRP. All its addresses
    // lie between the image base and the end of the file-backed load segments.
    if (proposed.data.addressEnd >= machine.resolverReach ||
        proposed.data.end >= fallback.data.end) {
      return (layout: fallback, packed: null);
    }
    return (layout: proposed, packed: packed);
  }();

  /// Where each section of an image without a loader holds addresses.
  late final _places = [
    for (final section in [constObjects, data])
      _addressPlaces(section.pointers.keys),
  ];

  _ElfLayout get layout => _image.layout;
  _ElfBaseFixups? get _packed => _image.packed;

  /// Register loaded sections before encoding symbols that refer to them.
  late final file = ElfFile(
    machine,
    segments: layout.segmentCount,
    loadedEnd: layout.data.end,
    entry: switch (entry) {
      null => 0,
      final symbol =>
        addresses[symbol] ?? (throw ImageError('No entry function $symbol.')),
    },
  );

  List<ElfSymbol> get _symbols => [
    for (final name in _imported)
      (
        name: importedName(name),
        type: .none,
        section: 0,
        value: 0,
        binding: isOptionalImport(name) ? .weak : .global,
        bytes: 0,
      ),
    for (final name in _exported)
      (
        name: name,
        type: .function,
        section: file.index('.text'),
        value: addresses[code.exports[name]]!,
        binding: .global,
        bytes: 0,
      ),
    for (final (:name, :symbol) in _copied)
      (
        name: name,
        type: .object,
        section: file.index(backedBytes < data.memoryBytes ? '.bss' : '.data'),
        value: addresses[symbol]!,
        binding: .global,
        bytes: linuxVariables[name]!.bytes,
      ),
  ];

  /// The table for tools: every function, then the symbols of the loader.
  late final _toolSymbols = () {
    final names = ElfNames();
    final symbols = encodeElfSymbols([
      for (final name in code.functionNames)
        (
          name: name,
          type: .function,
          section: file.index('.text'),
          value: addresses[name]!,
          binding: .local,
          bytes: 0,
        ),
      ..._symbols,
    ], names);
    return (symbols: symbols, names: names.finish());
  }();

  late final _nameBytes = () {
    for (final library in _libraries) {
      names[library];
    }
    if (name case final name?) names[name];
    for (final name in _loaded) {
      names[name];
    }
    _versions.nameAll();
    return names.finish();
  }();

  late final Uint8List _interpreter = Uint8List.fromList([
    ...machine.interpreter.codeUnits,
    0,
  ]);

  late final hash = elfHashTable(_loaded);

  /// What tools find the build ID of the program in, as the one it tells.
  late final Uint8List _note =
      (ByteWriter(.little)
            ..u32(4)
            ..u32(code.buildId.length)
            ..u32(3) // NT_GNU_BUILD_ID.
            ..text('GNU', 4)
            ..bytes(code.buildId))
          .finish();

  _ElfLayout _layout(_ElfBaseFixups? packed, {_ElfLayout? pageResidues}) {
    final packedCount = packed?.sites.length ?? 0;
    return _ElfLayout(
      pageBytes: max(
        libraries.pageBytes(machine),
        max(constants.alignment, max(constObjects.alignment, data.alignment)),
      ),
      alignment: max(16, max(code.alignment, code.text.alignment)),
      constantAlignment: max(16, constants.alignment),
      objectAlignment: max(code.alignment, constObjects.alignment),
      dataAlignment: max(code.alignment, data.alignment),
      stubBytes: machine.stubBytes,
      separateSegments: _segmentCount,
      tables: {
        if (_interpreted) 'interp': _interpreter.length,
        'note': _note.length,
        if (_standalone)
          'relative': 8 * (_places[0].length + _places[1].length)
        else ...{
          'hash': hash.length,
          'dynsym': (_loaded.length + 1) * elfSymbolBytes,
          'dynstr': _nameBytes.length,
          'rela':
              (_imported.length +
                  code.copies.length +
                  _fixups.length -
                  packedCount +
                  (packedCount == 0 ? 0 : 1)) *
              ElfHeaders.relocationBytes,
          if (_versions.isNotEmpty) ...{
            'versym': _versions.ofSymbols.length,
            'verneed': _versions.needed.length,
          },
        },
      },
      constantBytes: constants.bytes.length + (packed?.tapeBytes ?? 0),
      codeBytes: code.text.bytes.length,
      importCount: _imported.length,
      fixupBytes: packed == null ? 0 : machine.resolverBytes,
      dynamicBytes: _standalone ? 0 : _dynamicEntries(null).length * 16,
      constObjectBytes: constObjects.bytes.length,
      dataBytes: backedBytes,
      pageResidues: pageResidues,
    );
  }

  bool get _hasData => data.memoryBytes != 0;
  bool get _hasConstant => !_standalone || constObjects.bytes.isNotEmpty;

  // Without a constant mapping there is no writable tail to extend.
  bool get _dataSegment => backedBytes != 0 || (!_hasConstant && _hasData);

  int get _segmentCount =>
      4 + // headers and constants, build ID, code, non-executable stack
      (entry != null ? 1 : 0) +
      (_interpreted ? 1 : 0) +
      (_standalone ? 0 : 1) +
      (_hasThreadSegment ? 1 : 0) +
      (_hasConstant ? 2 : 0) +
      (_dataSegment ? 1 : 0);

  late final addresses = () {
    final symbols = code.addresses(
      textAt: layout['text'].address,
      stubsAt: layout['stubs'].address,
      stubBytes: machine.stubBytes,
      constantsAt: layout['constants'].address,
      objectsAt: layout['constObjects'].address,
      dataAt: layout['data'].address,
    );
    if (initialization case final init?) {
      if (init.count != 0) {
        symbols[init.base] = 0;
        symbols[init.relative] = layout['relative'].address;
      }
      if (init.seal) {
        symbols[init.sealFrom] = _constantSegment.address;
        symbols[init.sealTo] = layout.constantEnd;
      }
    }
    return symbols;
  }();

  // The kernel can use a smaller page than the ELF alignment. Map the
  // prefix as well so the entire range passed to mprotect is present.
  ElfPart get _constantSegment {
    final region = layout.constant;
    if (!_standalone) return region;
    final pad = region.address % layout.pageBytes;
    return ElfPart(
      region.offset - pad,
      region.address - pad,
      region.bytes + pad,
    );
  }

  /// What tells the loader about the tables, where [layout] says.
  List<(int, int)> _dynamicEntries(_ElfLayout? layout) {
    const needed = 1, hash = 4, strings = 5, symbols = 6, relocations = 7;
    const relocationsSize = 8, relocationSize = 9, stringsSize = 10;
    const symbolSize = 11, fini = 13, soname = 14, debug = 21, flags = 30;
    const symbolVersions = 0x6ffffff0, versions = 0x6ffffffe;
    const versionCount = 0x6fffffff;
    const moreFlags = 0x6ffffffb, bindNow = 8, now = 1, isProgram = 0x8000000;
    // An executable calling dlopen can use $ORIGIN without DT_RUNPATH.
    // Signal this before the working directory can change (ELF gABI 8.4.1).
    const origin = 1;
    final mayLoad = entry != null && _imported.contains('dlopen');
    int at(String part) => layout?[part].address ?? 0;
    int size(String part) => layout?[part].bytes ?? 0;
    return [
      for (final library in _libraries) (needed, names[library]),
      if (name case final name?) (soname, names[name]),
      if (code.finalizer case final symbol?)
        (fini, layout == null ? 0 : addresses[symbol]!),
      (hash, at('hash')),
      (strings, at('dynstr')),
      (symbols, at('dynsym')),
      (stringsSize, size('dynstr')),
      (symbolSize, elfSymbolBytes),
      (relocations, at('rela')),
      (relocationsSize, size('rela')),
      (relocationSize, ElfHeaders.relocationBytes),
      (flags, bindNow | (mayLoad ? origin : 0)),
      (moreFlags, now | (entry == null ? 0 : isProgram)),
      if (_versions.isNotEmpty) ...[
        (symbolVersions, at('versym')),
        (versions, at('verneed')),
        (versionCount, _versions.libraryCount),
      ],
      if (entry != null) (debug, 0),
      (0, 0),
    ];
  }

  Uint8List _dynamic() {
    final out = ByteWriter(.little);
    for (final (tag, value) in _dynamicEntries(layout)) {
      out
        ..u64(tag)
        ..u64(value);
    }
    return out.finish();
  }

  /// What the loader fills in: import slots, and references between objects.
  Uint8List _relocations() {
    final out = ByteWriter(.little);
    void add(int address, int type, int symbol, int value) => out
      ..u64(address)
      ..u64(symbol << 32 | type)
      ..u64(value);
    for (var i = 0; i < _imported.length; i++) {
      add(layout['slots'].address + i * 8, machine.slotRelocation, i + 1, 0);
    }
    for (final symbol in code.copies) {
      final number = _loaded.indexOf(
        importedName(symbol),
        _imported.length + _exported.length,
      );
      add(addresses[symbol]!, machine.copyRelocation, number + 1, 0);
    }
    for (final fixup in _fixups) {
      final target = fixup.target;
      if (_packed?.sites.contains(fixup) ?? false) continue;
      final at = _fixupAddress(fixup);
      if (code.importNumbers[target] case final number?) {
        add(at, machine.absoluteRelocation, number + 1, 0);
      } else {
        add(at, machine.baseRelocation, 0, _fixupValue(fixup));
      }
    }
    if (_packed case final packed?) {
      add(
        _fixupAddress(packed.first),
        machine.indirectRelocation,
        0,
        layout['fixupCode'].address,
      );
    }
    return out.finish();
  }

  int _fixupAddress(_ElfObjectRelocation fixup) =>
      layout[fixup.writable ? 'data' : 'constObjects'].address + fixup.offset;

  int _fixupValue(_ElfObjectRelocation fixup) =>
      symbolAddress(addresses, fixup.target);

  Uint8List _fixupCode() {
    if (_packed != null) {
      final at = layout['fixupCode'].address;
      final tape = layout['constants'].address + constants.bytes.length;
      return machine.resolveBases(at, tape);
    }
    return Uint8List(0);
  }

  Iterable<ByteSection> _segments() sync* {
    final out = ByteWriter(.little);
    _writeSegments(out);
    yield (ElfHeaders.fileBytes, [out.finish()]);
    ByteSection section(String name, Uint8List bytes) =>
        (layout[name].offset, [bytes]);
    if (_interpreted) yield section('interp', _interpreter);
    yield section('note', _note);
    if (_standalone) {
      final places = ByteWriter(.little);
      for (final (i, name) in const ['constObjects', 'data'].indexed) {
        final address = layout[name].address;
        for (final word in _places[i]) {
          places.u64(word.isEven ? address + word : word);
        }
      }
      yield section('relative', places.finish());
    } else {
      yield section('hash', hash);
      yield section('dynsym', encodeElfSymbols(_symbols, names));
      yield section('dynstr', _nameBytes);
      yield section('rela', _relocations());
      if (_versions.isNotEmpty) {
        yield section('versym', _versions.ofSymbols);
        yield section('verneed', _versions.needed);
      }
    }
    yield (layout['constants'].offset, code.constantChunks(addresses));
    if (_packed case final packed?) {
      yield (
        layout['constants'].offset + constants.bytes.length,
        [packed.tape(_fixupAddress, _fixupValue)],
      );
    }
    final text = layout['text'];
    yield (text.offset, code.textChunks(addresses, text.address));
    if (!_standalone) {
      yield section(
        'stubs',
        machine.stubs(
          _imported,
          layout['stubs'].address,
          layout['slots'].address,
        ),
      );
      yield section('fixupCode', _fixupCode());
      yield section('dynamic', _dynamic());
      yield section('slots', Uint8List(_imported.length * 8));
    }
    yield section('constObjects', _resolved(constObjects));
    yield section(
      'data',
      Uint8List.sublistView(_resolved(data), 0, backedBytes),
    );
  }

  /// The bytes of [section]. Without a loader, each word that holds an address
  /// has the offset of its referent from where the image is loaded.
  Uint8List _resolved(DataSection section) {
    if (!_standalone || section.pointers.isEmpty) return section.bytes;
    final bytes = Uint8List.fromList(section.bytes);
    final words = ByteData.sublistView(bytes);
    section.pointers.forEach((offset, target) {
      words.setUint64(offset, symbolAddress(addresses, target), .little);
    });
    return bytes;
  }

  ByteImage build() {
    _loadedSections();
    if (namesFunctions) {
      file.append(
        '.symtab',
        2,
        _toolSymbols.symbols,
        link: '.strtab',
        info: code.functionNames.length + 1,
        entryBytes: elfSymbolBytes,
        alignment: 8,
      );
      file.append('.strtab', 3, _toolSymbols.names);
    }
    return file.finish(_segments());
  }
}
