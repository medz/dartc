part of '../coff.dart';

/// The objects in the file [name], an object or a library of them, by the names
/// that they define. An object is read once something needs it.
Map<String, InputObject Function()> readCoffInput(
  Uint8List bytes,
  String name,
  CoffMachine machine,
) => readObjects(
  bytes,
  name,
  (bytes, name) => _isImport(bytes)
      ? _readImport(bytes, name, machine)
      : _CoffInput(bytes, name, machine),
  (symbol) => symbol,
);

/// Whether an object has no code but tells of one function of a DLL.
bool _isImport(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  return bytes.length >= 20 &&
      data.getUint32(0, .little) == _wideMark &&
      data.getUint16(4, .little) == 0;
}

/// What the machine and the number of sections are in the header of an object
/// with many sections, and in some files that are no objects.
const _wideMark = 0xffff0000;

InputImport _readImport(Uint8List bytes, String name, CoffMachine machine) {
  final data = ByteData.sublistView(bytes);
  if (data.getUint16(6, .little) != machine.number) {
    throw ImageError('$name is for another machine.');
  }
  final [symbol, library, ...others] = utf8
      .decode(Uint8List.sublistView(bytes, 20), allowMalformed: true)
      .split('\x00');
  const code = 0, plain = 1, exportedAs = 4;
  final use = data.getUint16(18, .little);
  final function = switch ((use & 3, use >> 2 & 7)) {
    (code, plain) => symbol,
    (code, exportedAs) => others.first,
    _ => throw ImageError('not supported yet: how $name imports $symbol.'),
  };
  return InputImport(name, symbol, '$function@$library');
}

/// The sections, symbols and relocations of an object, whose header has one of
/// two forms. Symbols count sections from 1.
final class _CoffInput(
  final Uint8List _bytes,
  @override final String name,
  final CoffMachine _machine,
) implements InputObject {
  late final _data = ByteData.sublistView(_bytes);
  late final _isWide =
      _bytes.length >= 56 && _data.getUint32(0, .little) == _wideMark;
  late final int _symbolBytes = _isWide ? 20 : _coffSymbolBytes;
  late final int _count = _isWide ? _long(44) : _short(2);
  late final int _symbolsAt = _long(_isWide ? 48 : 8);
  late final int _symbolCount = _long(_isWide ? 52 : 12);
  late final int _namesAt = _symbolsAt + _symbolCount * _symbolBytes;
  late final int _headersAt = _isWide ? 56 : CoffHeaders.fileBytes;
  final _sections = <int, InputSection>{};
  final _commons = <InputSection>[];

  /// The sections of which a program keeps one of several with the same name.
  final _shared = <int>{};

  /// The functions of the system's table by the sections with their code.
  late final _frames = _readFrames();
  final _tables = <int>[];

  /// Why no program can have this object, which matters once one needs it.
  String? _refusal;

  @override
  final symbols = <String, InputSymbol>{};
  @override
  Set<String> get optional => const {};

  static const _external = 2, _weakExternal = 105;

  int _short(int at) => _data.getUint16(at, .little);
  int _long(int at) => _data.getUint32(at, .little);
  int _header(int section) =>
      _headersAt + (section - 1) * CoffHeaders.sectionBytes;

  this {
    if (_bytes.length < CoffHeaders.fileBytes) {
      throw ImageError('$name is not a COFF object.');
    }
    if (_isWide && _short(4) < 2) {
      throw ImageError('$name has no code yet; compile it without /GL.');
    }
    if (_short(_isWide ? 6 : 0) != _machine.number) {
      throw ImageError('$name is for another machine.');
    }
    for (var i = 1; i <= _count; i++) {
      _look(i);
    }
    for (var i = 0; i < _symbolCount; i++) {
      final at = _symbolsAt + i * _symbolBytes;
      _addSymbol(at);
      i += _bytes[at + _symbolBytes - 1];
    }
  }

  /// No code refers to what the system or the C library runs or reads, so every
  /// section is looked at.
  void _look(int section) {
    final text = _sectionName(section);
    if (text == '.pdata' || text.startsWith(r'.pdata$')) _tables.add(section);
    if (text.startsWith(r'.CRT$') ||
        text.startsWith('.ctors') ||
        text.startsWith('.dtors')) {
      _refusal =
          'not supported yet: functions that run by themselves, in $name.';
    }
    if (text.startsWith('.idata')) {
      _refusal =
          '$name is from an import library of GCC; use one that lib.exe or '
          'llvm-dlltool made.';
    }
  }

  void _addSymbol(int at) {
    const chosen = 0x1000, anyOne = 1;
    final use = _bytes[at + _symbolBytes - 2];
    final section = _sectionOf(at), value = _long(at + 8);
    if (section > 0 && use == _static && _bytes[at + _symbolBytes - 1] > 0) {
      // What follows the symbol of a section tells how the linker chooses.
      if (_long(_header(section) + 36) & chosen != 0 &&
          _bytes[at + _symbolBytes + 14] != anyOne) {
        _shared.add(section);
      }
    } else if (use == _external && section > 0) {
      symbols[_symbolName(at)] = InputSymbol(
        section,
        value,
        isWeak: _shared.contains(section),
      );
    } else if (use == _external && section == 0 && value != 0) {
      // Several objects can declare it.
      final place = InputSection(
        .data,
        Uint8List(0),
        value,
        value < 16 ? 1 << (value - 1).bitLength : 16,
        () => const [],
      );
      final number = _count + 1 + _commons.length;
      symbols[_symbolName(at)] = InputSymbol(
        number,
        0,
        isWeak: true,
        shared: place,
      );
      _commons.add(place);
    } else if (use == _weakExternal) {
      // The next entry tells what it means if no other object defines it.
      final other = _symbolsAt + _long(at + _symbolBytes) * _symbolBytes;
      if (_sectionOf(other) > 0) {
        symbols[_symbolName(at)] = InputSymbol(
          _sectionOf(other),
          _long(other + 8),
          isWeak: true,
        );
      }
    }
  }

  int _sectionOf(int symbol) => _isWide
      ? _data.getInt32(symbol + 12, .little)
      : _data.getInt16(symbol + 12, .little);

  String _symbolName(int at) => _long(at) == 0
      ? _textAt(_namesAt + _long(at + 4), _bytes.length)
      : _textAt(at, at + 8);

  String _sectionName(int section) {
    final at = _header(section), text = _textAt(at, at + 8);
    return text.startsWith('/')
        ? _textAt(_namesAt + int.parse(text.substring(1)), _bytes.length)
        : text;
  }

  /// The text at [at], which ends at a zero or at [limit].
  String _textAt(int at, int limit) {
    var end = at;
    while (end < limit && _bytes[end] != 0) {
      end++;
    }
    return utf8.decode(
      Uint8List.sublistView(_bytes, at, end),
      allowMalformed: true,
    );
  }

  @override
  InputSection section(int number) {
    if (_refusal case final reason?) throw ImageError(reason);
    return number > _count
        ? _commons[number - _count - 1]
        : _sections[number] ??= _read(number);
  }

  InputSection _read(int number) {
    const code = 0x20, zeros = 0x80, writable = 0x80000000;
    // Code can reach the first value of a variable without a relocation.
    if (_sectionName(number).split(r'$').first == '.tls') {
      _refuse('thread-local variables in $name');
    }
    final at = _header(number), flags = _long(at + 36);
    final size = _long(at + 16), start = _long(at + 20);
    final isZero = flags & zeros != 0;
    var bytes = isZero
        ? Uint8List(0)
        : Uint8List.sublistView(_bytes, start, start + size);
    final isCode = flags & code != 0;
    // The distance from a symbol is in the instruction, which the linker fills.
    if (isCode && _machine == .arm64) bytes = Uint8List.fromList(bytes);
    final references = _references(number, bytes);
    final alignment = flags >> 20 & 15;
    return InputSection(
      isCode
          ? .code
          : flags & writable != 0
          ? .data
          : references.any((r) => r.kind == .address)
          ? .readOnly
          : .constants,
      bytes,
      isZero ? size : 0,
      alignment == 0 ? 16 : 1 << alignment - 1,
      () => references,
      frames: _frames[number] ?? const [],
    );
  }

  /// Where the relocations of [section] are.
  Iterable<int> _relocations(int section) sync* {
    final at = _header(section), isMany = _long(at + 36) & 1 << 24 != 0;
    final first = _long(at + 24);
    final count = isMany ? _long(first) : _short(at + 32);
    for (var i = isMany ? 1 : 0; i < count; i++) {
      yield first + i * CoffHeaders.relocationBytes;
    }
  }

  List<InputReference> _references(int section, Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    final result = <InputReference>[];
    for (final entry in _relocations(section)) {
      final at = _long(entry), type = _short(entry + 8);
      if (type == 0) continue;
      final (kind, addend) = _machine == .arm64
          ? _arm64(data, at, type)
          : _x64(data, at, type);
      final to = _placeOf(_long(entry + 4));
      const pointer = '__imp_';
      if (!to.name.startsWith(pointer)) {
        result.add(InputReference(at, kind, to, addend));
        continue;
      }
      result.add(
        InputReference(
          at,
          switch (kind) {
            .relative => .indirectLoad,
            .page => .indirectPage,
            .pageOffset => .indirectPageOffset,
            _ => _refuse('how $name uses ${to.name}'),
          },
          InputPlace(0, 0, to.name.substring(pointer.length)),
          addend,
        ),
      );
    }
    return result;
  }

  InputPlace _placeOf(int symbol) {
    final at = _symbolsAt + symbol * _symbolBytes;
    final use = _bytes[at + _symbolBytes - 2], section = _sectionOf(at);
    if (use == _external || use == _weakExternal) {
      return InputPlace(0, 0, _symbolName(at));
    }
    if (section <= 0) _refuse('${_symbolName(at)} in $name');
    return InputPlace(section, _long(at + 8), '');
  }

  Never _refuse(String what) => throw ImageError('not supported yet: $what.');

  /// What is for [type], and what it adds to the address of its symbol.
  (InputReferenceKind, int) _x64(ByteData data, int at, int type) =>
      switch (type) {
        1 => (.address, data.getInt64(at, .little)),
        3 => (.inImage, data.getInt32(at, .little)),
        // Up to five bytes of the instruction follow the distance.
        >= 4 && <= 9 => (.relative, data.getInt32(at, .little) - type),
        _ => _refuseType(type),
      };

  (InputReferenceKind, int) _arm64(ByteData data, int at, int type) {
    const page = 4, addition = 6, access = 7;
    switch (type) {
      case 2:
        return (.inImage, data.getInt32(at, .little));
      case 3:
        final word = data.getUint32(at, .little);
        return (.call, (word & 0x3ffffff).toSigned(26) << 2);
      case 14:
        return (.address, data.getInt64(at, .little));
      case 17:
        return (.relative, data.getInt32(at, .little) - 4);
      case page:
        final word = data.getUint32(at, .little);
        const field = 0x60ffffe0;
        data.setUint32(at, word & ~field, .little);
        final distance = word >> 29 & 3 | word >> 3 & 0x1ffffc;
        return (.page, distance.toSigned(21));
      case addition || access:
        final word = data.getUint32(at, .little);
        const field = 0xfff << 10;
        data.setUint32(at, word & ~field, .little);
        final scale = type == access ? arm64LoadScale(word) ?? 0 : 0;
        return (.pageOffset, (word >> 10 & 0xfff) << scale);
      default:
        return _refuseType(type);
    }
  }

  Never _refuseType(int type) {
    final threads = _machine == .x64 ? type == 11 : type >= 8 && type <= 11;
    _refuse(
      threads ? 'thread-local variables in $name' : 'relocation $type in $name',
    );
  }

  Map<int, List<InputFrame>> _readFrames() {
    final result = <int, List<InputFrame>>{};
    final size = _machine.functionBytes;
    for (final table in _tables) {
      final start = _long(_header(table) + 20);
      final places = {
        for (final entry in _relocations(table))
          _long(entry): _definitionOf(_long(entry + 4)),
      };
      final count = _long(_header(table) + 16) ~/ size;
      for (var i = 0; i < count; i++) {
        final at = i * size;
        InputPlace? place(int field) {
          final to = places[at + field];
          final more = _long(start + at + field);
          return to == null
              ? null
              : InputPlace(to.section, to.offset + more, '');
        }

        final from = place(0), end = _machine == .x64 ? place(4) : from;
        if (from == null) continue;
        if (end == null) throw ImageError('$name tells no end of a function.');
        (result[from.section] ??= []).add(
          InputFrame(
            from.offset,
            end.offset,
            place(size - 4),
            _long(start + at + size - 4),
          ),
        );
      }
    }
    for (final frames in result.values) {
      frames.sort((a, b) => a.start.compareTo(b.start));
    }
    return result;
  }

  /// Where the object itself defines the symbol [number].
  InputPlace _definitionOf(int number) {
    final at = _symbolsAt + number * _symbolBytes;
    return InputPlace(_sectionOf(at), _long(at + 8), '');
  }
}
