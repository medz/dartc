part of '../dartc_object.dart';

/// The bytes of one kind, and what is where in them.
final class _InputPart() {
  final out = BytesBuilder();
  final symbols = <String, int>{};
  final pointers = <int, String>{};
  int alignment = 16;

  int get length => out.length;

  void align(int boundary, {int fill = 0}) {
    final gap = -out.length % boundary;
    out.add(Uint8List(gap)..fillRange(0, gap, fill));
  }

  DataSection data({
    int zeroBytes = 0,
    List<SymbolDifference> differences = const [],
  }) => DataSection._(
    out.takeBytes(),
    symbols,
    alignment,
    pointers: pointers,
    zeroBytes: zeroBytes,
    differences: differences,
  );
}

/// Makes one object of the sections that an [InputLink] took. What these refer
/// to has names there, so that the program is linked as without them.
final class _InputWriter(final InputLink _link) {
  final _parts = {for (final kind in InputKind.values) kind: _InputPart()};
  late final _data = _parts[InputKind.data]!;
  late final _readOnly = _parts[InputKind.readOnly]!;

  /// Where each section starts in its part.
  final _starts = <int>[];

  /// One past the last variable, whose bytes may all be zero.
  int _end = 0;

  final _copies = <String>[];

  /// The words that hold the addresses of what is not in the program.
  final _words = <String, String>{};
  final _relocations = <Relocation>[];
  final _differences = <InputKind, List<SymbolDifference>>{
    .constants: [],
    .readOnly: [],
  };
  late final Uint8List _code;
  late final _instructions = ByteData.sublistView(_code);

  _InputPart _partOf(InputSection section) =>
      section.zeroBytes == 0 ? _parts[section.kind]! : _data;

  NativeObject write() {
    _place();
    _code = _parts[InputKind.code]!.out.takeBytes();
    _readOnly.align(8);
    for (final (i, from) in _link._sections.indexed) {
      for (final r in from.references) {
        final at = _starts[i] + r.at;
        switch (from.section.kind) {
          case .code:
            _bind(at, from, r);
          case .readOnly || .data when r.kind == .address:
            _partOf(from.section).pointers[at] = _named(from, r);
          case .constants || .readOnly when r.kind == .inImage:
            _measure(from, at, imageStart, r);
          // Only Windows has all constants in one section.
          case .readOnly when r.kind == .relative && _link._placeOf == null:
            _refuse(from);
          case .constants || .readOnly when r.kind == .relative:
            _measure(from, at, _exact(from, '$_section$i', r.at), r);
          default:
            _refuse(from);
        }
      }
    }
    final code = _parts[InputKind.code]!;
    final bytes = _data.length;
    return NativeObject._(
      .take(
        _code,
        code.symbols,
        _relocations,
        const [],
        code.alignment,
        _frames(),
      ),
      _parts[InputKind.constants]!.data(
        differences: _differences[InputKind.constants]!,
      ),
      _readOnly.data(differences: _differences[InputKind.readOnly]!),
      _data.data(zeroBytes: _end - bytes),
      {
        ..._link.imports,
        ..._relocations.map((r) => r.symbol).where(isOptionalImport),
        for (final part in [_readOnly, _data])
          ...part.pointers.values.where(isOptionalImport),
      },
      const {},
      null,
      null,
      16,
      null,
      const [],
      _copies,
    );
  }

  /// Has the word [at] bytes into its part hold the distance from [base] to
  /// what [r] means.
  void _measure(_Taken from, int at, String base, InputReference r) =>
      _differences[from.section.kind]!.add((
        offset: at,
        base: base,
        target: _named(from, r),
      ));

  List<CodeFrame> _frames() => [
    for (final (i, from) in _link._sections.indexed)
      for (final InputFrame(:start, :end, :entry, :packed)
          in from.section.frames)
        CodeFrame(
          _starts[i] + start,
          _starts[i] + end,
          const [],
          FrameEntry(switch (entry) {
            null => null,
            InputPlace(:final section, :final offset) => _exact(
              from,
              _link._named(from.object, section),
              offset,
            ),
          }, packed),
        ),
  ];

  /// Variables without initial values come after all others.
  void _place() {
    final sections = _link._sections;
    for (final taken in sections) {
      final section = taken.section;
      final part = _partOf(section);
      part.alignment = max(part.alignment, section.alignment);
      if (section.zeroBytes == 0) {
        // What lies between functions never runs.
        final fill = section.kind == .code ? 0xcc : 0;
        part.align(section.alignment, fill: fill);
      }
      _starts.add(part.length);
      part.out.add(section.bytes);
    }
    _end = _data.length;
    for (final (i, from) in sections.indexed) {
      if (from.section.zeroBytes != 0) {
        _starts[i] = aligned(_end, from.section.alignment);
        _end = _starts[i] + from.section.zeroBytes;
      }
      final _InputPart(:symbols) = _partOf(from.section);
      symbols['$_section$i'] = _starts[i];
      if (from.section.name case final name?) symbols[name] = _starts[i];
    }
    _link._roots.forEach((alias, root) {
      final (object, symbol) = root;
      final number = _link._numbers[object]![symbol.section]!;
      _partOf(sections[number].section).symbols[alias] =
          _starts[number] + symbol.offset;
    });
  }

  Never _refuse(_Taken from) => throw ImageError(
    'not supported yet: a reference in ${from.object.name}.',
  );

  /// The name of the place [distance] bytes after [base].
  String _exact(_Taken from, String base, int distance) {
    if (distance == 0) return base;
    final name = '$base+$distance';
    for (final _InputPart(:symbols) in _parts.values) {
      if (symbols[base] case final at?) {
        symbols[name] = at + distance;
        return name;
      }
    }
    throw ImageError(
      'not supported yet: ${from.object.name} uses what follows '
      '${importedName(base)} of the system.',
    );
  }

  String _named(_Taken from, InputReference r) {
    final (base, offset) = _link._target(from, r.to);
    return _exact(from, base, offset + r.addend);
  }

  /// What [r] means for code that has its address built in. A variable of the
  /// system gets a copy for this, which the system then uses too.
  (String, int) _direct(_Taken from, InputReference r) {
    final (base, offset) = _link._target(from, r.to);
    if (isOptionalImport(base)) {
      throw ImageError(
        'not supported yet: ${from.object.name} takes the address of '
        '${r.to.name}, which can be missing; compile it with -fPIC.',
      );
    }
    if (_link._variables[importedName(base)] case final variable?
        when base.startsWith(_imported)) {
      // All names of a variable mean one copy.
      final first = '$_imported${variable.names.first}';
      if (!_copies.contains(first)) {
        _copies.add(first);
        _end = aligned(_end, 16);
        _data.symbols[first] = _end;
        _end += variable.bytes;
      }
      _data.symbols[base] = _data.symbols[first]!;
    }
    return (base, offset);
  }

  /// The word with the address of [target].
  String _word(String target) => _words.putIfAbsent(target, () {
    if (_link._placeOf != null && isInputImport(target)) {
      return importSlot(target);
    }
    final name = '${_section}word.${_words.length}';
    _readOnly.symbols[name] = _readOnly.length;
    _readOnly.pointers[_readOnly.length] = target;
    _readOnly.out.add(Uint8List(8));
    return name;
  });

  /// Binds the instruction at [at].
  void _bind(int at, _Taken from, InputReference r) {
    void relocate(RelocationKind kind, String symbol, [int addend = 0]) {
      _relocations.add(Relocation(at, kind, symbol, addend));
    }

    // A distance of x64 counts from the end of its four bytes.
    const end = 4;
    switch (r.kind) {
      case .call when _link._isArm64:
        relocate(.call26, _named(from, r));
      case .call:
        final (base, offset) = _link._target(from, r.to);
        relocate(.call32, base, offset + r.addend + end);
      case .relative:
        final (base, offset) = _direct(from, r);
        relocate(.relative32, base, offset + r.addend + end);
      case .page || .pageOffset:
        final (base, offset) = _direct(from, r);
        relocate(
          r.kind == .page ? .page21 : .pageOffset12,
          _exact(from, base, offset + r.addend),
        );
      case .indirectLoad || .indirect:
        const load = 0x8b, address = 0x8d;
        final (base, offset) = _link._target(from, r.to);
        if (r.kind == .indirectLoad &&
            base.startsWith(_section) &&
            _code[at - 2] == load) {
          _code[at - 2] = address;
          relocate(.relative32, base, offset + r.addend + end);
        } else {
          final word = _word(_exact(from, base, offset));
          relocate(.relative32, word, r.addend + end);
        }
      case .indirectPage || .indirectPageOffset:
        const load = 0xf9400000, add = 0x91000000;
        final isPage = r.kind == .indirectPage;
        final target = _named(from, r);
        final isHere = target.startsWith(_section);
        if (isHere && !isPage) {
          final instruction = _instructions.getUint32(at, .little);
          if (instruction & 0xffc00000 != load) _refuse(from);
          final register = instruction & 0x3fffff;
          _instructions.setUint32(at, add | register, .little);
        }
        relocate(
          isPage ? .page21 : .pageOffset12,
          isHere ? target : _word(target),
        );
      case .inImage:
        final (base, offset) = _link._target(from, r.to);
        relocate(.inImage, base, offset + r.addend);
      case .address:
        _refuse(from);
    }
  }
}

extension JoinedObjects on NativeObject {
  /// This program with the code of C in [other].
  NativeObject joining(NativeObject other) => NativeObject._(
    text._followedBy(other.text),
    _constants._followedBy(other._constants),
    readOnly._followedBy(other.readOnly),
    data._followedBy(other.data),
    [...externals, ...other.externals],
    exports,
    finalizer,
    _buildIdSymbol,
    max(alignment, other.alignment),
    _entry,
    overlays,
    other.copies,
  );
}

extension on TextSection {
  TextSection _followedBy(TextSection other) {
    final start = aligned(bytes.length, other.alignment);
    return .take(
      Uint8List(start + other.bytes.length)
        ..setAll(0, bytes)
        ..setAll(start, other.bytes),
      {
        ...symbols,
        for (final MapEntry(:key, :value) in other.symbols.entries)
          key: start + value,
      },
      [
        ...relocations,
        for (final r in other.relocations)
          Relocation(start + r.offset, r.kind, r.symbol, r.addend),
      ],
      safepoints,
      max(alignment, other.alignment),
      [...frames, for (final f in other.frames) f.at(start)],
      lines,
    );
  }
}

extension on DataSection {
  /// What only has zeros at the end of this stays there, so the bytes of
  /// [other] come before it and move it. It moves by whole pages of ADRP, as
  /// code can have built in that a symbol starts one.
  DataSection _followedBy(DataSection other) {
    if (other.memoryBytes == 0) return this;
    final boundary = max(alignment, other.alignment);
    final start = aligned(bytes.length, other.alignment);
    final filled = start + other.bytes.length;
    final hasZeros = zeroBytes != 0 || _next > bytes.length;
    final moved = hasZeros && other.bytes.isNotEmpty
        ? aligned(filled - bytes.length, max(boundary, 4096))
        : 0;
    final int ownEnd = max(filled, moved + max(memoryBytes, _next));
    final zerosFrom = aligned(
      max(0, ownEnd - other.bytes.length),
      other.alignment,
    );
    int own(int at) => at < bytes.length ? at : at + moved;
    int others(int at) => at < other.bytes.length || other.zeroBytes == 0
        ? start + at
        : zerosFrom + at;
    final end = other.zeroBytes == 0 ? ownEnd : zerosFrom + other.memoryBytes;
    return DataSection._(
      Uint8List(filled)
        ..setAll(0, bytes)
        ..setAll(start, other.bytes),
      {
        for (final MapEntry(:key, :value) in offsets.entries) key: own(value),
        for (final MapEntry(:key, :value) in other.offsets.entries)
          key: others(value),
      },
      boundary,
      pointers: {
        ...pointers,
        for (final MapEntry(:key, :value) in other.pointers.entries)
          start + key: value,
      },
      differences: [
        ...differences,
        for (final (:offset, :base, :target) in other.differences)
          (offset: start + offset, base: base, target: target),
      ],
      zeroBytes: end - filled,
    );
  }
}
