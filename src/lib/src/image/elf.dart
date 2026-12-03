import 'dart:typed_data';

import 'package:dartc_compiler/emit.dart';

import 'bytes.dart';
import 'elf_base_fixups.dart';
import 'elf_headers.dart';
import 'elf_layout.dart';
import 'elf_machine.dart';
import 'elf_symbols.dart';
import 'pack.dart';
import 'relocate.dart';

/// What programs can find functions of C in, like with the official runtime.

/// Builds a Linux executable.
///
/// [entry] is where the system starts it. External functions are bound to the
/// system libraries then. With [namesFunctions], tools like profilers find the
/// name of every function.
Uint8List linkElf(
  EmittedCode code, {
  required String entry,
  bool namesFunctions = false,
}) => _ElfImage(code, entry: entry, namesFunctions: namesFunctions).build();

/// Builds a Linux library that programs load as [name].
Uint8List linkElfLibrary(
  EmittedCode code, {
  required String name,
  bool namesFunctions = false,
}) => _ElfImage(code, name: name, namesFunctions: namesFunctions).build();

final class _ElfImage(
  final EmittedCode code, {
  final String? entry,
  final String? name,
  final bool namesFunctions = false,
}) {
  late final machine = ElfMachine.of(code.architecture);
  final names = ElfNames();

  late final constants = packParts({
    ...code.data,
    for (final MapEntry(key: name, value: entries) in code.tables.entries)
      name: Uint8List(entries.length * 4),
  });
  late final constObjects = packObjects(code, writable: false);
  late final data = packObjects(code, writable: true);
  late final backedBytes = backedDataBytes(code, data, 16, rela: true);
  bool get _hasBss => backedBytes < data.bytes.length;

  static const _libraries = ['libc.so.6', 'libm.so.6'];
  late final _imported = code.externals;
  late final _importNumbers = {
    for (final (i, name) in _imported.indexed) name: i + 1,
  };
  late final _exported = code.exports.keys.toList();
  late final _fixups = [
    for (final MapEntry(key: name, value: object) in code.objects.entries)
      for (final MapEntry(key: word, value: target)
          in object.references.entries)
        (
          writable: object.writable,
          offset: (object.writable ? data : constObjects).offsets[name]! + word,
          target: target,
          addend: object.addends[word] ?? 0,
        ),
  ];
  ElfBaseFixups? _packRelativeFixups(int imageEnd) {
    if (entry != linuxEntrySymbol) return null;
    return ElfBaseFixups.pack(
      _fixups,
      imports: _importNumbers,
      backedBytes: backedBytes,
      // Only addends that fit even in the larger RELA image go in the table.
      addendLimit: 0xffffffff - imageEnd,
      stubBytes: machine.resolverBytes,
      alignment: code.alignment,
    );
  }

  late final ({ElfLayout layout, ElfBaseFixups? packed}) _image = () {
    final fallback = _layout(null);
    final packed = _packRelativeFixups(
      fallback.data.address + data.bytes.length,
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

  ElfLayout get layout => _image.layout;
  ElfBaseFixups? get _packed => _image.packed;

  /// The sections that the file tells about, in order.
  late final _sections = [
    if (entry != null) '.interp',
    '.note.gnu.build-id',
    '.hash',
    '.dynsym',
    '.dynstr',
    '.rela.dyn',
    '.rodata',
    '.text',
    '.dynamic',
    '.got',
    '.data.rel.ro',
    '.data',
    if (_hasBss) '.bss',
    if (namesFunctions) ...['.symtab', '.strtab'],
    '.shstrtab',
  ];

  int _section(String name) => _sections.indexOf(name) + 1;

  List<ElfSymbol> _symbols(Map<String, int> addresses) => [
    for (final name in _imported)
      (name: name, type: .none, section: 0, value: 0, isGlobal: true),
    for (final name in _exported)
      (
        name: name,
        type: .function,
        section: _section('.text'),
        value: addresses[code.exports[name]] ?? 0,
        isGlobal: true,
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
          section: _section('.text'),
          value: addresses[name]!,
          isGlobal: false,
        ),
      ..._symbols(addresses),
    ], names);
    return (symbols: symbols, names: names.finish());
  }();

  late final _nameBytes = () {
    for (final library in _libraries) {
      names[library];
    }
    if (name case final name?) names[name];
    encodeElfSymbols(_symbols(const {}), names);
    return names.finish();
  }();

  late final Uint8List _interpreter = Uint8List.fromList([
    ...machine.interpreter.codeUnits,
    0,
  ]);

  late final hash = elfHashTable([..._imported, ..._exported]);

  /// What tools find the build ID of the program in, as the one it tells.
  late final Uint8List _note =
      (ByteWriter(.little)
            ..u32(4)
            ..u32(code.buildId.length)
            ..u32(3) // NT_GNU_BUILD_ID.
            ..text('GNU', 4)
            ..bytes(code.buildId))
          .finish();

  ElfLayout _layout(ElfBaseFixups? packed, {ElfLayout? pageResidues}) {
    final packedCount = packed?.sites.length ?? 0;
    return ElfLayout(
      pageBytes: machine.pageBytes,
      alignment: code.alignment,
      stubBytes: machine.stubBytes,
      headerBytes:
          ElfHeaders.fileBytes + _segmentCount * ElfHeaders.segmentBytes,
      tables: {
        if (entry != null) 'interp': _interpreter.length,
        'note': _note.length,
        'hash': hash.length,
        'dynsym': (_imported.length + _exported.length + 1) * elfSymbolBytes,
        'dynstr': _nameBytes.length,
        'rela':
            (_imported.length +
                _fixups.length -
                packedCount +
                (packedCount == 0 ? 0 : 1)) *
            ElfHeaders.relocationBytes,
      },
      constantBytes: constants.bytes.length + (packed?.tapeBytes ?? 0),
      codeBytes: code.text.length,
      importCount: _imported.length,
      fixupBytes: packed == null ? 0 : machine.resolverBytes,
      dynamicBytes: _dynamicEntries(null).length * 16,
      constObjectBytes: constObjects.bytes.length,
      dataBytes: backedBytes,
      pageResidues: pageResidues,
    );
  }

  bool get _hasData => data.bytes.isNotEmpty;

  int get _segmentCount => (entry == null ? 7 : 9) + (_hasData ? 1 : 0);

  late final Map<String, int> addresses = {
    for (final (i, name) in _imported.indexed)
      name: layout['stubs'].address + i * machine.stubBytes,
    for (final (offsets, part) in [
      (code.functions, 'text'),
      (constants.offsets, 'constants'),
      (constObjects.offsets, 'constObjects'),
      (data.offsets, 'data'),
    ])
      for (final MapEntry(:key, :value) in offsets.entries)
        key: layout[part].address + value,
  };

  /// What tells the loader about the tables, where [layout] says.
  List<(int, int)> _dynamicEntries(ElfLayout? layout) {
    const needed = 1, hash = 4, strings = 5, symbols = 6, relocations = 7;
    const relocationsSize = 8, relocationSize = 9, stringsSize = 10;
    const symbolSize = 11, soname = 14, debug = 21, flags = 30;
    const moreFlags = 0x6ffffffb, bindNow = 8, now = 1, isProgram = 0x8000000;
    int at(String part) => layout?[part].address ?? 0;
    int size(String part) => layout?[part].bytes ?? 0;
    return [
      for (final library in _libraries) (needed, names[library]),
      if (name case final name?) (soname, names[name]),
      (hash, at('hash')),
      (strings, at('dynstr')),
      (symbols, at('dynsym')),
      (stringsSize, size('dynstr')),
      (symbolSize, elfSymbolBytes),
      (relocations, at('rela')),
      (relocationsSize, size('rela')),
      (relocationSize, ElfHeaders.relocationBytes),
      (flags, bindNow),
      (moreFlags, now | (entry == null ? 0 : isProgram)),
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
    for (final fixup in _fixups) {
      final (:target, :addend, writable: _, offset: _) = fixup;
      if (_packed?.sites.contains(fixup) ?? false) continue;
      final at = _fixupAddress(fixup);
      if (_importNumbers[target] case final number?) {
        add(at, machine.absoluteRelocation, number, addend);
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

  int _fixupAddress(ElfObjectRelocation fixup) =>
      layout[fixup.writable ? 'data' : 'constObjects'].address + fixup.offset;

  int _fixupValue(ElfObjectRelocation fixup) =>
      (addresses[fixup.target] ??
          (throw ImageError('No symbol ${fixup.target}.'))) +
      fixup.addend;

  Uint8List _fixupCode() {
    if (_packed != null) {
      final at = layout['fixupCode'].address;
      final tape = layout['constants'].address + constants.bytes.length;
      return machine.resolveBases(at, tape);
    }
    return Uint8List(0);
  }

  Uint8List _text() {
    final text = Uint8List.fromList(code.text);
    relocate(text, layout['text'].address, code.relocations, addresses);
    return text;
  }

  Uint8List _constants() {
    final bytes = constants.bytes;
    code.tables.forEach((name, entries) {
      fillTable(bytes, constants.offsets[name]!, name, entries, addresses);
    });
    if (_packed case final packed?) {
      return (BytesBuilder(copy: false)
            ..add(bytes)
            ..add(packed.tape(_fixupAddress, _fixupValue)))
          .takeBytes();
    }
    return bytes;
  }

  Uint8List build() {
    final contents = {
      if (entry != null) 'interp': _interpreter,
      'note': _note,
      'hash': hash,
      'dynsym': encodeElfSymbols(
        _symbols(addresses),
        names,
        weak: code.weakExternals,
      ),
      'dynstr': _nameBytes,
      'rela': _relocations(),
      'constants': _constants(),
      'text': _text(),
      'stubs': machine.stubs(
        _imported,
        layout['stubs'].address,
        layout['slots'].address,
      ),
      'fixupCode': _fixupCode(),
      'dynamic': _dynamic(),
      'slots': Uint8List(_imported.length * 8),
      'constObjects': constObjects.bytes,
      'data': Uint8List.sublistView(data.bytes, 0, backedBytes),
    };
    final out = ByteWriter(.little);
    final sectionNames = ElfNames();
    for (final name in _sections) {
      sectionNames[name];
    }
    // Tables that are not loaded, each with the alignment of its entries.
    final unloaded = {
      if (namesFunctions) ...{
        '.symtab': (_toolSymbols.symbols, 8),
        '.strtab': (_toolSymbols.names, 1),
      },
      '.shstrtab': (sectionNames.finish(), 1),
    };
    final parts = <String, ElfPart>{};
    var at = layout['data'].end;
    unloaded.forEach((name, table) {
      final (bytes, alignment) = table;
      at = (at + alignment - 1) ~/ alignment * alignment;
      parts[name] = ElfPart(at, 0, bytes.length);
      at += bytes.length;
    });
    final sectionsAt = (at + 7) ~/ 8 * 8;
    writeElfHeader(
      out,
      type: 3,
      machine: machine.number,
      entry: switch (entry) {
        null => 0,
        final entry =>
          addresses[entry] ?? (throw ImageError('No entry function $entry.')),
      },
      segments: _segmentCount,
      sectionsAt: sectionsAt,
      sections: _sections.length + 1,
    );
    _writeSegments(out);
    contents.forEach((name, bytes) {
      out
        ..zeros(layout[name].offset - out.length)
        ..bytes(bytes);
    });
    unloaded.forEach((name, table) {
      out
        ..zeros(parts[name]!.offset - out.length)
        ..bytes(table.$1);
    });
    out.align(8);
    _writeLoadedSections(out, sectionNames);
    _writeUnloadedSections(out, sectionNames, parts);
    return out.finish();
  }

  void _writeSegments(ByteWriter out) {
    const load = 1, dynamic = 2, interpreter = 3, note = 4, headers = 6;
    const stack = 0x6474e551, constantAfter = 0x6474e552;
    const execute = 1, write = 2, read = 4;
    void segment(int type, int flags, ElfPart part, {int? memory, int? align}) {
      writeElfSegment(
        out,
        type: type,
        flags: flags,
        offset: part.offset,
        address: part.address,
        fileBytes: part.bytes,
        memoryBytes: memory ?? part.bytes,
        alignment: align ?? machine.pageBytes,
      );
    }

    final constantBytes = layout.constantEnd - layout.constant.address;
    if (entry != null) {
      const start = ElfHeaders.fileBytes;
      final bytes = _segmentCount * ElfHeaders.segmentBytes;
      segment(headers, read, ElfPart(start, start, bytes), align: 8);
      segment(interpreter, read, layout['interp'], align: 1);
    }
    segment(load, read, layout.headers);
    segment(note, read, layout['note'], align: 4);
    segment(load, read | execute, layout.code);
    segment(load, read | write, layout.constant, memory: constantBytes);
    // Nothing loads a segment without bytes.
    if (_hasData) {
      segment(load, read | write, layout.data, memory: data.bytes.length);
    }
    segment(dynamic, read | write, layout['dynamic'], align: 8);
    segment(stack, read | write, ElfPart(0, 0, 0), align: 16);
    segment(
      constantAfter,
      read,
      layout.constant,
      memory: constantBytes,
      align: 1,
    );
  }

  void _writeLoadedSections(ByteWriter out, ElfNames names) {
    const program = 1, strings = 3, relocations = 4, hash = 5, dynamic = 6;
    const note = 7, noBits = 8;
    const symbols = 11, write = 1, allocate = 2, execute = 4;
    out.zeros(ElfHeaders.sectionBytes);
    void section(
      String name,
      int type,
      int flags,
      ElfPart part, {
      int link = 0,
      int info = 0,
      int entryBytes = 0,
      int alignment = 16,
    }) => writeElfSection(
      out,
      name: names[name],
      type: type,
      flags: flags,
      address: part.address,
      offset: part.offset,
      bytes: part.bytes,
      link: link,
      info: info,
      entryBytes: entryBytes,
      alignment: alignment,
    );
    final dynamicSymbols = _section('.dynsym');
    final dynamicNames = _section('.dynstr');
    if (entry != null) {
      section('.interp', program, allocate, layout['interp'], alignment: 1);
    }
    final buildId = layout['note'];
    section('.note.gnu.build-id', note, allocate, buildId, alignment: 4);
    section('.hash', hash, allocate, layout['hash'], link: dynamicSymbols);
    section(
      '.dynsym',
      symbols,
      allocate,
      layout['dynsym'],
      link: dynamicNames,
      info: 1,
      entryBytes: elfSymbolBytes,
    );
    section('.dynstr', strings, allocate, layout['dynstr'], alignment: 1);
    section(
      '.rela.dyn',
      relocations,
      allocate,
      layout['rela'],
      link: dynamicSymbols,
      entryBytes: ElfHeaders.relocationBytes,
    );
    section('.rodata', program, allocate, layout['constants']);
    section('.text', program, allocate | execute, layout.code);
    section(
      '.dynamic',
      dynamic,
      allocate | write,
      layout['dynamic'],
      link: dynamicNames,
      entryBytes: 16,
    );
    section('.got', program, allocate | write, layout['slots']);
    final objects = layout['constObjects'];
    section('.data.rel.ro', program, allocate | write, objects);
    section('.data', program, allocate | write, layout.data);
    if (_hasBss) {
      final end = layout.data;
      section(
        '.bss',
        noBits,
        allocate | write,
        ElfPart(end.end, end.addressEnd, data.bytes.length - end.bytes),
      );
    }
  }

  /// The sections that only tools read: symbols and names.
  void _writeUnloadedSections(
    ByteWriter out,
    ElfNames names,
    Map<String, ElfPart> unloaded,
  ) {
    // Tools read a table of all symbols; 11 would be one for loaders.
    const strings = 3, symbols = 2;
    unloaded.forEach((name, part) {
      final isSymbols = name == '.symtab';
      writeElfSection(
        out,
        name: names[name],
        type: isSymbols ? symbols : strings,
        flags: 0,
        address: 0,
        offset: part.offset,
        bytes: part.bytes,
        link: isSymbols ? _section('.strtab') : 0,
        info: isSymbols ? code.functionNames.length + 1 : 0,
        entryBytes: isSymbols ? elfSymbolBytes : 0,
        alignment: isSymbols ? 8 : 1,
      );
    });
  }
}
