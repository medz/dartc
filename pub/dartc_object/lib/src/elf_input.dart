part of '../elf.dart';

/// The objects in the file [name], an object or a library of them, by the names
/// that they define. An object is read once something needs it.
Map<String, InputObject Function()> readElfInput(
  Uint8List bytes,
  String name,
  ElfMachine machine,
) => readObjects(
  bytes,
  name,
  (bytes, name) => _ElfInput(bytes, name, machine),
  (symbol) => symbol,
);

final class _ElfInput(
  final Uint8List _bytes,
  @override final String name,
  final ElfMachine _machine,
) implements InputObject {
  late final _data = ByteData.sublistView(_bytes);
  var _count = 0, _symbolCount = 0, _symbolsAt = 0, _namesAt = 0;
  late final int _sectionsAt = _data.getUint64(40, .little);
  final _sections = <int, InputSection>{};
  final _references = <int, int>{};

  /// Why no program can have this object, which matters once one needs it.
  String? _refusal;

  @override
  final symbols = <String, InputSymbol>{};
  @override
  final optional = <String>{};

  /// The sections of variables that several objects can declare, from
  /// [_count] on.
  final _commons = <InputSection>[];

  static const _undefined = 0, _absolute = 0xfff1, _common = 0xfff2;

  int _field(int section, int at) =>
      _data.getUint64(_sectionsAt + section * 64 + at, .little);
  int _type(int section) =>
      _data.getUint32(_sectionsAt + section * 64 + 4, .little);
  int _info(int section) =>
      _data.getUint32(_sectionsAt + section * 64 + 44, .little);
  int _link(int section) =>
      _data.getUint32(_sectionsAt + section * 64 + 40, .little);

  this {
    if (_bytes.length < 64 || _data.getUint32(0) != 0x7f454c46) {
      throw ImageError('$name is not an ELF object.');
    }
    final found = _data.getUint16(18, .little);
    if (found != _machine.number || _data.getUint16(16, .little) != 1) {
      throw ImageError('$name is for another machine.');
    }
    _count = _data.getUint16(60, .little);
    var table = 0;
    for (var i = 1; i < _count; i++) {
      // No code refers to what the system runs, so every section is looked at.
      final type = _type(i), text = _sectionName(i);
      if (type == 2) table = i;
      if (type == 4) _references[_info(i)] = i;
      if (type >= 14 && type <= 16 ||
          text.startsWith('.ctors') ||
          text.startsWith('.dtors')) {
        _refusal =
            'not supported yet: functions that run by themselves, in $name.';
      }
      const execute = 4, retain = 0x200000;
      if (text == '.note.GNU-stack' && _field(i, 8) & execute != 0) {
        _refusal = '$name needs a stack that can hold code.';
      }
      if (_field(i, 8) & retain != 0) {
        _refusal = 'not supported yet: $text in $name.';
      }
    }
    if (table == 0) return;
    _symbolsAt = _field(table, 24);
    _symbolCount = _field(table, 32) ~/ elfSymbolBytes;
    _namesAt = _field(_link(table), 24);
    for (var i = _info(table); i < _symbolCount; i++) {
      final at = _symbolsAt + i * elfSymbolBytes;
      final isWeak = _bytes[at + 4] >> 4 == 2;
      final section = _data.getUint16(at + 6, .little);
      final text = _symbolName(at), value = _data.getUint64(at + 8, .little);
      if (_bytes[at + 4] & 15 == 10) {
        _refusal = 'not supported yet: $text in $name is chosen late.';
      }
      if (section == _undefined) {
        if (isWeak) optional.add(text);
      } else if (section == _common) {
        final size = _data.getUint64(at + 16, .little);
        final place = InputSection(
          .data,
          Uint8List(0),
          size,
          value,
          () => const [],
        );
        final number = _count + _commons.length;
        symbols[text] = InputSymbol(number, 0, isWeak: true, shared: place);
        _commons.add(place);
      } else {
        symbols[text] = InputSymbol(section, value, isWeak: isWeak);
      }
    }
  }

  String _sectionName(int section) => _textAt(
    _bytes,
    _field(_data.getUint16(62, .little), 24) +
        _data.getUint32(_sectionsAt + section * 64, .little),
  );

  String _symbolName(int at) {
    final start = _namesAt + _data.getUint32(at, .little);
    return _textAt(_bytes, start);
  }

  @override
  InputSection section(int number) {
    if (_refusal case final reason?) throw ImageError(reason);
    return number >= _count && number != _absolute
        ? _commons[number - _count]
        : _sections[number] ??= _read(number);
  }

  InputSection _read(int number) {
    const write = 1, allocate = 2, execute = 4, thread = 0x400;
    if (number == _absolute) {
      throw ImageError('not supported yet: a fixed address in $name.');
    }
    final flags = _field(number, 8), size = _field(number, 32);
    if (flags & thread != 0) {
      throw ImageError('not supported yet: thread-local variables in $name.');
    }
    if (flags & allocate == 0) {
      throw ImageError('$name uses a section that no program has.');
    }
    final isZero = _type(number) == 8, offset = _field(number, 24);
    final references = _references[number];
    final InputKind kind;
    if (flags & execute != 0) {
      kind = .code;
    } else if (flags & write == 0) {
      kind = .constants;
    } else {
      final isReadOnly = _sectionName(number).startsWith('.data.rel.ro');
      kind = isReadOnly ? .readOnly : .data;
    }
    return InputSection(
      kind,
      isZero
          ? Uint8List(0)
          : Uint8List.sublistView(_bytes, offset, offset + size),
      isZero ? size : 0,
      max(1, _field(number, 48)),
      () => references == null ? const [] : _referencesOf(references),
    );
  }

  List<InputReference> _referencesOf(int section) {
    final start = _field(section, 24), end = start + _field(section, 32);
    return [
      for (var at = start; at < end; at += ElfHeaders.relocationBytes)
        _reference(
          _data.getUint64(at, .little),
          _data.getUint32(at + 8, .little),
          _data.getUint32(at + 12, .little),
          _data.getInt64(at + 16, .little),
        ),
    ];
  }

  InputReference _reference(int at, int type, int symbol, int addend) {
    final entry = _symbolsAt + symbol * elfSymbolBytes;
    final section = _data.getUint16(entry + 6, .little);
    final isLocal = _bytes[entry + 4] >> 4 == 0;
    final to = isLocal
        ? InputPlace(section, _data.getUint64(entry + 8, .little), '')
        : InputPlace(0, 0, _symbolName(entry));
    return InputReference(at, _kind(type), to, addend);
  }

  InputReferenceKind _kind(int type) => switch ((_machine, type)) {
    (.x64, 1) || (.arm64, 257) => .address,
    (.x64, 2) || (.arm64, 261) => .relative,
    (.x64, 4) || (.arm64, 282 || 283) => .call,
    (.x64, 41 || 42) => .indirectLoad,
    (.x64, 9) => .indirect,
    (.arm64, 275 || 276) => .page,
    (.arm64, 277 || 278 || >= 284 && <= 286 || 299) => .pageOffset,
    (.arm64, 311) => .indirectPage,
    (.arm64, 312) => .indirectPageOffset,
    (.x64, 10 || 11) || (.arm64, >= 258 && <= 272 || 313) => throw ImageError(
      '$name needs a fixed address; compile it with -fPIC.',
    ),
    (.x64, >= 16 && <= 23 || 6 || 7) || (.arm64, >= 512) => throw ImageError(
      'not supported yet: thread-local variables in $name.',
    ),
    _ => throw ImageError('not supported yet: relocation $type in $name.'),
  };
}

String _textAt(Uint8List bytes, int start) => utf8.decode(
  Uint8List.sublistView(bytes, start, bytes.indexOf(0, start)),
  allowMalformed: true,
);
