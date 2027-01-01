part of '../elf.dart';

// What sections are for.
const _write = 1, _allocate = 2, _execute = 4;

/// A section of an object file.
final class _Section(
  final String name,
  final Uint8List bytes,
  final int flags,
  final int alignment,
  final Map<String, int> offsets, {
  final DataSection? data,
}) {
  final relocations = ByteWriter(.little);

  void relocate(int at, int type, int symbol, int addend) => relocations
    ..u64(at)
    ..u64(symbol << 32 | type)
    ..u64(addend);
}

/// Builds an object file for linkers, of [code] that exports functions.
Uint8List writeElfObject(NativeObject code, ElfMachine machine) {
  code.checkPageOffsets();
  return _ElfObject(code, machine).write();
}

final class _ElfObject(final NativeObject code, final ElfMachine machine) {
  late final _sections = [
    _Section(
      '.text',
      // The original instructions can still be used by the final linker.
      (BytesBuilder(copy: false)
            ..add(code.text.bytes)
            ..add([for (final _ in code.taken.keys) ...machine.jump]))
          .toBytes(),
      _allocate | _execute,
      max(machine.textAlignment, max(code.alignment, code.text.alignment)),
      code.text.symbols,
    ),
    for (final (name, data, flags) in [
      ('.rodata', code.constants, _allocate),
      ('.data.rel.ro', code.readOnly, _allocate | _write),
      ('.data', code.data, _allocate | _write),
    ])
      if (data.offsets.isNotEmpty)
        _Section(
          name,
          data.contents,
          flags,
          data.alignment,
          data.offsets,
          data: data,
        ),
    // The host linker gathers these into its image's DT_FINI_ARRAY.
    if (code.finalizer != null)
      _Section('.fini_array', Uint8List(8), _allocate | _write, 8, const {}),
  ];

  late final _places = {
    for (final (i, section) in _sections.indexed)
      for (final MapEntry(:key, :value) in section.offsets.entries)
        key: (i + 1, value),
  };

  /// A section symbol names its base. Local references add their byte offset.
  List<ElfSymbol> get _symbols => [
    for (var i = 1; i <= _sections.length; i++)
      (
        name: '',
        type: .section,
        section: i,
        value: 0,
        binding: .local,
        bytes: 0,
      ),
    for (final MapEntry(:key, :value) in code.exports.entries)
      (
        name: key,
        type: .function,
        section: 1,
        value: code.text.symbols[value]!,
        binding: .global,
        bytes: 0,
      ),
    for (final name in code.externals)
      (
        name: name,
        type: .none,
        section: 0,
        value: 0,
        binding: .global,
        bytes: 0,
      ),
  ];

  /// The symbol and what is added to its address, for what is called [name].
  (int, int) _target(String name) {
    if (_places[name] case final place?) return place;
    final index = code.importNumbers[name];
    if (index == null) throw ImageError('No symbol $name.');
    return (_sections.length + 1 + code.exports.length + index, 0);
  }

  void _relocate() {
    final text = _sections.first;
    final words = ByteData.sublistView(text.bytes);
    int jumpAt(String name) =>
        code.text.bytes.length + code.taken[name]! * machine.jump.length;
    for (final Relocation(:offset, :kind, :symbol, addend: within)
        in code.text.relocations) {
      final isTaken = !kind.isCall && code.taken.containsKey(symbol);
      final (number, addend) = isTaken ? (1, jumpAt(symbol)) : _target(symbol);
      final value = addend + within + machine.addend;
      if (number == 1 && _bindText(words, offset, kind, value)) continue;
      final type = switch (kind) {
        .pageOffset12 => switch (arm64LoadScale(
          words.getUint32(offset, .little),
        )) {
          null => 277,
          final scale => const [278, 284, 285, 286, 299][scale],
        },
        .call26 => words.getUint32(offset, .little) >>> 26 == 5 ? 282 : 283,
        .page21 => 275,
        .call32 => 4,
        .relative32 => 2,
        .inImage => throw StateError(symbol),
      };
      text.relocate(offset, type, number, value);
    }
    for (final name in code.taken.keys) {
      text.relocate(
        jumpAt(name) + machine.jumpOffset,
        machine.jumpRelocation,
        _target(name).$1,
        machine.addend,
      );
    }

    for (final section in _sections.skip(1)) {
      final data = section.data;
      if (data == null) {
        final (number, addend) = _target(code.finalizer!);
        section.relocate(0, machine.absoluteRelocation, number, addend);
        continue;
      }
      for (final (:offset, :base, :target) in data.differences) {
        final (number, addend) = _target(target);
        // ELF subtracts the site. Adjust the addend to subtract the table base.
        section.relocate(
          offset,
          machine.distanceRelocation,
          number,
          addend + offset - data.offsets[base]!,
        );
      }
      data.pointers.forEach((at, target) {
        final (number, addend) = _target(target);
        section.relocate(at, machine.absoluteRelocation, number, addend);
      });
    }
  }

  /// Within this input section the text base cancels in S + A - P.
  /// Leave page references, other sections, imports and long branches
  /// to the host linker. The x64 addend already includes the PC bias.
  bool _bindText(ByteData words, int at, RelocationKind kind, int target) {
    switch (kind) {
      case .call26:
        return tryBindArm64Branch(words, at, target);
      case .call32 || .relative32:
        final displacement = target - at;
        if (displacement.bitLength >= 32) return false;
        words.setInt32(at, displacement, .little);
        return true;
      case .page21 || .pageOffset12 || .inImage:
        return false;
    }
  }

  Uint8List write() {
    _relocate();
    final file = ElfFile(machine), names = ElfNames();
    const program = 1, table = 2, strings = 3, relocations = 4, linked = 0x40;
    const finalizers = 15;
    for (final s in _sections) {
      file.append(
        s.name,
        s.name == '.fini_array' ? finalizers : program,
        s.bytes,
        flags: s.flags,
        alignment: s.alignment,
      );
    }
    for (final s in _sections) {
      if (s.relocations.length == 0) continue;
      file.append(
        '.rela${s.name}',
        relocations,
        s.relocations.finish(),
        flags: linked,
        link: '.symtab',
        info: file.index(s.name),
        alignment: 8,
        entryBytes: ElfHeaders.relocationBytes,
      );
    }
    file.append('.note.GNU-stack', program, Uint8List(0));
    file.append(
      '.symtab',
      table,
      encodeElfSymbols(_symbols, names),
      link: '.strtab',
      info: _sections.length + 1,
      entryBytes: elfSymbolBytes,
      alignment: 8,
    );
    file.append('.strtab', strings, names.finish());
    return file.finish().bytes;
  }
}
