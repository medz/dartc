part of '../macho.dart';

const _magic = 0xfeedfacf, _universal = 0xcafebabe;

/// The objects in the file [name], an object or a library of them, by the names
/// that they define. An object is read once something needs it.
Map<String, InputObject Function()> readMachoInput(
  Uint8List bytes,
  String name,
  MachoMachine machine,
) => readObjects(
  _slice(bytes, name, machine),
  name,
  (bytes, name) => _MachoInput(bytes, name, machine),
  _nameInC,
);

/// C starts the symbols of all its names with an underscore.
String _nameInC(String symbol) =>
    symbol.startsWith('_') ? symbol.substring(1) : '\x01$symbol';

/// The part of a file that is for [machine].
Uint8List _slice(Uint8List bytes, String name, MachoMachine machine) {
  final data = ByteData.sublistView(bytes);
  if (bytes.length < 8 || data.getUint32(0) != _universal) return bytes;
  for (var i = data.getUint32(4), at = 8; i > 0; i--, at += 20) {
    if (data.getUint32(at) == machine.type &&
        data.getUint32(at + 4) & 0xffffff == machine.subtype) {
      final start = data.getUint32(at + 8);
      return .sublistView(bytes, start, start + data.getUint32(at + 12));
    }
  }
  throw ImageError('$name has no code for ${machine.name}.');
}

final class _MachoInput(
  final Uint8List _bytes,
  @override final String name,
  final MachoMachine _machine,
) implements InputObject {
  late final _data = ByteData.sublistView(_bytes);

  /// Where the header of each section is, which symbols count from 1.
  final _headers = [0];
  final _sections = <int, InputSection>{};
  final _commons = <InputSection>[];
  var _symbolsAt = 0, _namesAt = 0;

  /// Why no program can have this object, which matters once one needs it.
  String? _refusal;

  @override
  final symbols = <String, InputSymbol>{};
  @override
  final optional = <String>{};

  int _word(int at) => _data.getUint32(at, .little);
  int _long(int at) => _data.getUint64(at, .little);
  int _address(int section) => _long(_headers[section] + 32);

  this {
    if (_bytes.length < 32 || _word(0) != _magic || _word(12) != 1) {
      throw ImageError('$name is not a Mach-O object.');
    }
    if (_word(4) != _machine.type) {
      throw ImageError('$name is for another machine.');
    }
    const segment = 0x19, symbolTable = 2, build = 0x32;
    var count = 0;
    for (var i = _word(16), at = 32; i > 0; i--, at += _word(at + 4)) {
      switch (_word(at)) {
        case segment:
          for (var i = 0; i < _word(at + 64); i++) {
            _addSection(at + 72 + i * 80);
          }
        case symbolTable:
          _symbolsAt = _word(at + 8);
          count = _word(at + 12);
          _namesAt = _word(at + 16);
        case build when _word(at + 8) != MachoPlatform.macos.number:
          throw ImageError('$name is for another system.');
      }
    }
    for (var i = 0; i < count; i++) {
      _addSymbol(_symbolsAt + i * symbolBytes);
    }
  }

  /// No code refers to what the system runs, so every section is looked at.
  void _addSection(int at) {
    const starts = 9, ends = 10, startOffsets = 0x16;
    final type = _bytes[at + 64];
    final text = _textAt(at, 16);
    if (type == starts ||
        type == ends ||
        type == startOffsets ||
        text.startsWith('__objc_')) {
      _refusal =
          'not supported yet: functions that run by themselves, in $name.';
    }
    _headers.add(at);
  }

  void _addSymbol(int at) {
    const external = 1, kinds = 0xe, debugging = 0xe0;
    const undefined = 0, inSection = 0xe, weakUse = 0x40, weak = 0x80;
    final type = _bytes[at + 4];
    if (type & external == 0 || type & debugging != 0) return;
    final text = _symbolName(at), value = _long(at + 8);
    final flags = _data.getUint16(at + 6, .little);
    switch (type & kinds) {
      case undefined when value != 0:
        // Several objects can declare it.
        final alignment = 1 << (flags >> 8 & 15);
        final place = InputSection(
          .data,
          Uint8List(0),
          value,
          alignment,
          () => const [],
        );
        final number = _headers.length + _commons.length;
        symbols[text] = InputSymbol(number, 0, isWeak: true, shared: place);
        _commons.add(place);
      case undefined:
        if (flags & weakUse != 0) optional.add(text);
      case inSection:
        final section = _bytes[at + 5];
        symbols[text] = InputSymbol(
          section,
          value - _address(section),
          isWeak: flags & weak != 0,
        );
      default:
        _refusal = 'not supported yet: how $name defines $text.';
    }
  }

  String _symbolName(int at) {
    final start = _namesAt + _word(at);
    return _nameInC(_textAt(start, _bytes.indexOf(0, start) - start));
  }

  String _textAt(int at, int length) {
    final text = utf8.decode(
      Uint8List.sublistView(_bytes, at, at + length),
      allowMalformed: true,
    );
    final end = text.indexOf('\x00');
    return end < 0 ? text : text.substring(0, end);
  }

  @override
  InputSection section(int number) {
    if (_refusal case final reason?) throw ImageError(reason);
    return number >= _headers.length
        ? _commons[number - _headers.length]
        : _sections[number] ??= _read(_headers[number], number);
  }

  InputSection _read(int at, int number) {
    const zeros = 1, manyZeros = 12, code = 0x80000400;
    final flags = _word(at + 64), type = flags & 0xff;
    if (type >= 0x11 && type <= 0x15) {
      throw ImageError('not supported yet: thread-local variables in $name.');
    }
    final isZero = type == zeros || type == manyZeros;
    final size = _long(at + 40), offset = _word(at + 48);
    return InputSection(
      switch ((_textAt(at + 16, 16), _textAt(at, 16))) {
        _ when flags & code != 0 => .code,
        ('__TEXT', _) => .constants,
        (_, '__const') => .readOnly,
        _ => .data,
      },
      isZero ? Uint8List(0) : .sublistView(_bytes, offset, offset + size),
      isZero ? size : 0,
      1 << _word(at + 52),
      () => _references(number, offset, _word(at + 56), _word(at + 60)),
    );
  }

  /// The references of [section], whose bytes start at [contents], from
  /// the [count] relocations at [start].
  List<InputReference> _references(
    int section,
    int contents,
    int start,
    int count,
  ) {
    const addend = 10;
    final result = <InputReference>[];
    final isArm = _machine == .arm64, end = start + count * 8;
    var added = 0;
    for (var next = start; next < end; next += 8) {
      final at = _word(next), entry = _word(next + 4), type = entry >>> 28;
      if (isArm && type == addend) {
        added = (entry & 0xffffff).toSigned(24);
        continue;
      }
      final isLong = entry >> 25 & 3 == 3;
      final written = isLong
          ? _data.getInt64(contents + at, .little)
          : _data.getInt32(contents + at, .little);
      if (type == _machine.subtractor) {
        // The distance from a place in this section is that from here and
        // from there to here.
        final base = _definition(entry), target = _word((next += 8) + 4);
        if (base.section != section || isLong) {
          throw ImageError('not supported yet: a distance in $name.');
        }
        final isNamed = _isNamed(target), here = at - base.offset;
        final to = isNamed ? _named(target) : _at(target & 0xff, written);
        final more = isNamed ? written + here : here;
        result.add(InputReference(at, .relative, to, more));
        continue;
      }
      final (kind, tail) = isArm ? (_armKind(type), 0) : _x64Kind(type);
      final isAddress = kind == .address;
      if (isAddress != isLong) {
        throw ImageError('$name needs a fixed address.');
      }
      if (_isNamed(entry)) {
        final more = isAddress
            ? written
            : isArm
            ? added
            : written - 4;
        result.add(InputReference(at, kind, _named(entry), more));
      } else if (isArm && !isAddress) {
        throw ImageError('not supported yet: a reference in $name.');
      } else {
        // The bytes tell the address that the target has in the object.
        final from = isAddress ? 0 : _address(section) + at + 4 + tail;
        final to = _at(entry & 0xff, from + written);
        result.add(InputReference(at, kind, to, isAddress ? 0 : -4 - tail));
      }
      added = 0;
    }
    return result;
  }

  InputPlace _at(int section, int address) =>
      InputPlace(section, address - _address(section), '');

  /// Whether the relocation [entry] tells a symbol, not a section.
  bool _isNamed(int entry) => entry & 1 << 27 != 0;

  int _symbolAt(int entry) => _symbolsAt + (entry & 0xffffff) * symbolBytes;

  InputPlace _named(int entry) {
    final at = _symbolAt(entry);
    return _bytes[at + 4] & 1 == 0
        ? _definition(entry)
        : InputPlace(0, 0, _symbolName(at));
  }

  /// Where the object itself defines the symbol of [entry].
  InputPlace _definition(int entry) {
    final at = _symbolAt(entry);
    return _at(_bytes[at + 5], _long(at + 8));
  }

  InputReferenceKind _armKind(int type) => switch (type) {
    0 => .address,
    2 => .call,
    3 => .page,
    4 => .pageOffset,
    5 => .indirectPage,
    6 => .indirectPageOffset,
    _ => _refuse(type, threads: type == 8 || type == 9),
  };

  /// Also how many bytes of the instruction follow the distance.
  (InputReferenceKind, int) _x64Kind(int type) => switch (type) {
    0 => (.address, 0),
    1 => (.relative, 0),
    2 => (.call, 0),
    3 => (.indirectLoad, 0),
    4 => (.indirect, 0),
    6 => (.relative, 1),
    7 => (.relative, 2),
    8 => (.relative, 4),
    _ => _refuse(type, threads: type == 9),
  };

  Never _refuse(int type, {required bool threads}) => throw ImageError(
    threads
        ? 'not supported yet: thread-local variables in $name.'
        : 'not supported yet: relocation $type in $name.',
  );
}
