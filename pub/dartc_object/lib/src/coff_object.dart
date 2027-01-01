part of '../coff.dart';

/// A section of an object. Its [symbols] mark its start and then every
/// [_reach] bytes, so that what a relocation adds stays small.
final class _CoffSection(
  final String name,
  final CoffUse use,
  final Uint8List bytes,
  final int alignment, {
  int? memoryBytes,
}) {
  final int length = memoryBytes ?? bytes.length;
  final relocations = <_CoffRelocation>[];
  late final List<int> symbols;
}

const _reach = 1 << 19;

/// Builds an object file for linkers, of [code] that exports functions.
Uint8List writeCoffObject(NativeObject code, CoffMachine machine) =>
    _CoffObject(
      code.finalizer == null
          ? code
          : code.including(
              [_registration(machine, code.finalizer!)],
              imports: const [_atExit],
            ),
      machine,
    ).write();

const _registers = 'coff.registers', _atExit = 'atexit';

/// Tells the C runtime of the image that has the code to call [finalizer] when
/// it shuts down.
Fragment _registration(CoffMachine machine, String finalizer) {
  final (code, relocations) = switch (machine) {
    // LEA RCX, [finalizer] and JMP atexit.
    .x64 => (
      const [0x48, 0x8d, 0x0d, 0, 0, 0, 0, 0xe9, 0, 0, 0, 0],
      [Relocation(3, .relative32, finalizer), Relocation(8, .call32, _atExit)],
    ),
    // ADRP and ADD to X0, and B atexit.
    .arm64 => (
      const [0, 0, 0, 0x90, 0, 0, 0, 0x91, 0, 0, 0, 0x14],
      [
        Relocation(0, .page21, finalizer),
        Relocation(4, .pageOffset12, finalizer),
        Relocation(8, .call26, _atExit),
      ],
    ),
  };
  return Fragment.assembled(
    _registers,
    TextSection(Uint8List.fromList(code), const {}, relocations),
  );
}

final class _CoffObject(final NativeObject code, final CoffMachine machine) {
  final _symbols = CoffSymbols();
  final _imports = <String, int>{};
  late final _unwinding = CoffUnwinding(code.text.frames, machine);

  late final _text = _CoffSection(
    '.text',
    .code,
    Uint8List.fromList(code.text.bytes),
    max(machine.textAlignment, max(code.alignment, code.text.alignment)),
  );
  late final _constants = _data('.rdata', .constants, code.constants);
  late final _readOnly = _data('.rdata', .constants, code.readOnly);
  late final _writable = _data('.data', .data, code.data);

  /// Where the words start that the file leaves out. The section repeats a
  /// part of the one before to keep their alignment.
  late final _zeroesAt = code.data.bytes.length & -code.data.alignment;
  late final _zeroes = _CoffSection(
    '.bss',
    .zeroes,
    Uint8List(0),
    code.data.alignment,
    memoryBytes: code.data.zeroBytes == 0
        ? 0
        : code.data.memoryBytes - _zeroesAt,
  );
  late final _entries = _CoffSection(
    '.xdata',
    .constants,
    _unwinding.entries,
    4,
  );
  late final _functions = _CoffSection(
    '.pdata',
    .constants,
    Uint8List(_unwinding.functions.length * machine.functionBytes),
    4,
  );

  /// An initializer registers the finalizer, as for a static object of C++.
  late final _initializers = _CoffSection(
    r'.CRT$XCU',
    .constants,
    Uint8List(code.finalizer == null ? 0 : 8),
    8,
  );

  late final _sections = [
    for (final section in [
      _text,
      _constants,
      _readOnly,
      _writable,
      _zeroes,
      _entries,
      _functions,
      _initializers,
    ])
      if (section == _text || section.length != 0) section,
  ];

  late final _places = <String, (_CoffSection, int)>{
    for (final (section, offsets) in [
      (_text, code.text.symbols),
      (_constants, code.constants.offsets),
      (_readOnly, code.readOnly.offsets),
    ])
      for (final MapEntry(:key, :value) in offsets.entries)
        key: (section, value),
    for (final MapEntry(:key, :value) in code.data.offsets.entries)
      key: value < code.data.bytes.length
          ? (_writable, value)
          : (_zeroes, value - _zeroesAt),
  };

  static _CoffSection _data(String name, CoffUse use, DataSection data) =>
      _CoffSection(name, use, Uint8List.fromList(data.bytes), data.alignment);

  /// Refers to [target] from the word at [site] of [section], and gives what the
  /// word has to add to the symbol.
  int _refer(
    _CoffSection section,
    int site,
    int type,
    (_CoffSection, int) target,
  ) {
    final (within, at) = target;
    final mark = (at ~/ _reach).clamp(0, within.symbols.length - 1);
    section.relocations.add(_CoffRelocation(site, within.symbols[mark], type));
    return at - mark * _reach;
  }

  int _name(_CoffSection section, int site, int type, String name) {
    if (_places[name] case final place?) {
      return _refer(section, site, type, place);
    }
    final symbol = _imports[name] ?? (throw ImageError('No symbol $name.'));
    section.relocations.add(_CoffRelocation(site, symbol, type));
    return 0;
  }

  void _number() {
    for (final (i, section) in _sections.indexed) {
      section.symbols = [
        _symbols.addSection(section.name, i + 1, section.length, 0),
        for (var at = _reach; at < section.length; at += _reach)
          _symbols.add(section.name, section: i + 1, value: at),
      ];
    }
    for (final MapEntry(:key, :value) in code.exports.entries) {
      _symbols.add(
        key,
        section: 1,
        value: code.text.symbols[value]!,
        isFunction: true,
        isExternal: true,
      );
    }
    for (final name in code.externals) {
      _imports[name] = _symbols.add(
        name,
        section: 0,
        value: 0,
        isFunction: true,
        isExternal: true,
      );
    }
  }

  void _relocateText() {
    final words = ByteData.sublistView(_text.bytes);
    for (final Relocation(:offset, :kind, :symbol, :addend)
        in code.text.relocations) {
      final local = code.text.symbols[symbol];
      switch (kind) {
        case .call32 || .relative32:
          final value = local != null
              ? local + addend - offset - 4
              : _name(_text, offset, machine.distance, symbol) + addend;
          words.setInt32(offset, value, .little);
        case .call26:
          if (local != null && tryBindArm64Branch(words, offset, local)) break;
          _name(_text, offset, _Arm64Relocation.branch, symbol);
        case .page21 || .pageOffset12:
          final type = _Arm64Relocation.of(words, offset, kind);
          final value = _name(_text, offset, type, symbol) + addend;
          _Arm64Relocation.add(words, offset, kind, value);
        case .inImage:
          throw StateError(symbol);
      }
    }
  }

  void _relocateData() {
    for (final (section, data) in [
      (_constants, code.constants),
      (_readOnly, code.readOnly),
      (_writable, code.data),
    ]) {
      final words = ByteData.sublistView(section.bytes);
      for (final (:offset, :base, :target) in data.differences) {
        // The linker subtracts the end of this word instead of the base.
        final value =
            _name(section, offset, machine.distance, target) +
            offset +
            4 -
            data.offsets[base]!;
        words.setInt32(offset, value, .little);
      }
      data.pointers.forEach((at, target) {
        final value = _name(section, at, machine.absolute, target);
        words.setUint64(at, value, .little);
      });
    }
    if (code.finalizer != null) {
      final target = (_text, code.text.symbols[_registers]!);
      final value = _refer(_initializers, 0, machine.absolute, target);
      ByteData.sublistView(_initializers.bytes).setUint64(0, value, .little);
    }
    final words = ByteData.sublistView(_functions.bytes);
    for (final (i, CodeEntry(:start, :end, :entry))
        in _unwinding.functions.indexed) {
      for (final (j, target) in [
        (_text, start),
        if (end != null) (_text, end),
        (_entries, entry),
      ].indexed) {
        final at = i * machine.functionBytes + 4 * j;
        final value = _refer(_functions, at, machine.imageRelative, target);
        words.setUint32(at, value, .little);
      }
    }
  }

  Uint8List write() {
    _number();
    _relocateText();
    _relocateData();
    final headers = ByteWriter(.little), body = ByteWriter(.little);
    final start =
        CoffHeaders.fileBytes + _sections.length * CoffHeaders.sectionBytes;
    for (final section in _sections) {
      final at = start + body.length;
      body.bytes(section.bytes);
      final relocationsAt = start + body.length;
      final count = section.relocations.length;
      final many = count >= _manyRelocations;
      if (many) _writeRelocation(body, _CoffRelocation(count + 1, 0, 0));
      for (final relocation in section.relocations) {
        _writeRelocation(body, relocation);
      }
      writeCoffSection(
        headers,
        section.name,
        section.use,
        fileBytes: section.length,
        fileAt: section.bytes.isEmpty ? 0 : at,
        relocationsAt: count == 0 ? 0 : relocationsAt,
        relocations: many ? count + 1 : count,
        alignment: section.alignment,
      );
    }
    final out = ByteWriter(.little);
    writeCoffHeader(
      out,
      machine,
      sections: _sections.length,
      symbolsAt: start + body.length,
      symbols: _symbols.length,
    );
    return (out
          ..bytes(headers.finish())
          ..bytes(body.finish())
          ..bytes(_symbols.finish()))
        .finish();
  }

  static void _writeRelocation(ByteWriter out, _CoffRelocation relocation) =>
      out
        ..u32(relocation.at)
        ..u32(relocation.symbol)
        ..u16(relocation.type);
}

/// A place in a section that the linker adds the address of a symbol to.
final class _CoffRelocation(final int at, final int symbol, final int type);
