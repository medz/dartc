import 'dart:typed_data';

import 'bytes.dart';
import 'macho_symbols.dart';

/// A `b` or `bl` at an offset in a fragment, awaiting the address of a function.
typedef CallSite = ({int offset, String symbol});

/// An ADRP and its following ADD that take the address of a symbol.
typedef AddressSite = ({int offset, String symbol});

/// The machine code of one function, with calls of others by their symbols.
final class Fragment(
  final String symbol,
  final Uint8List code,
  Iterable<CallSite> calls, [
  final List<AddressSite> addresses = const [],
]) {
  final List<CallSite> calls = .unmodifiable(calls);
}

/// A native text section before its final image address is known. Symbol and
/// branch offsets are in bytes from the beginning of the section.
final class TextSection(
  final Uint8List bytes,
  final Map<String, int> symbols,
  final List<CallSite> calls, [
  final List<AddressSite> addresses = const [],
]) {
  /// Lays out [fragments] after this section, keeping every branch symbolic.
  TextSection followedBy(Iterable<Fragment> fragments) {
    final text = BytesBuilder(copy: false)..add(bytes);
    final definitions = {...symbols},
        branches = [...calls],
        refs = [...addresses];
    for (final fragment in fragments) {
      if (definitions.containsKey(fragment.symbol)) {
        throw StateError('Duplicate text symbol ${fragment.symbol}.');
      }
      final at = text.length;
      definitions[fragment.symbol] = at;
      text.add(fragment.code);
      for (final (:offset, :symbol) in fragment.calls) {
        branches.add((offset: at + offset, symbol: symbol));
      }
      for (final (:offset, :symbol) in fragment.addresses) {
        refs.add((offset: at + offset, symbol: symbol));
      }
    }
    return TextSection(text.toBytes(), definitions, branches, refs);
  }
}

/// Writes the signed word displacement of an AArch64 B or BL instruction.
void bindArm64Branch(ByteData words, int at, int target, String symbol) {
  final distance = target - at;
  if (distance & 3 != 0 || (distance >> 2).bitLength >= 26) {
    throw RangeError(
      'Cannot encode an ARM64 branch to $symbol at byte displacement $distance.',
    );
  }
  final opcode = words.getUint32(at, .little) & 0xfc000000;
  words.setUint32(at, opcode | (distance >> 2) & 0x3ffffff, .little);
}

/// A relocatable macOS ARM64 object. Internal branches are resolved here.
Uint8List writeMachoObject(
  List<Fragment> fragments,
  Map<String, String> exports, {
  Map<String, Uint8List> data = const {},
  Set<String> imports = const {},
}) => _MachoObject(
  TextSection(Uint8List(0), const {}, const []).followedBy(fragments),
  exports,
  data,
  imports,
).write();

final class _MachoObject(
  final TextSection text,
  final Map<String, String> exports,
  final Map<String, Uint8List> data,
  final Set<String> imports,
) {
  final _data = ByteWriter(.little);
  final _offsets = <String, int>{};
  int get _sections => data.isEmpty ? 1 : 2;
  int get _commands => 72 + 80 * _sections + 24 + 24 + 80;
  int get _start => 32 + _commands;
  int get _dataAt => (text.bytes.length + 7) & -8;

  List<MachoSymbol> _symbols() {
    MachoSymbol entry(
      String name,
      int section,
      int at, {
      bool external = true,
    }) => (name: name, section: section, address: at, isExternal: external);
    final names = exports.keys.toList()..sort();
    return [
      for (final e in _offsets.entries)
        entry('l.${e.key}', 2, _dataAt + e.value, external: false),
      for (final name in names)
        entry('_$name', 1, text.symbols[exports[name]]!),
      for (final name in imports) entry('_$name', 0, 0),
    ];
  }

  Uint8List _relocations(List<MachoSymbol> symbols) {
    final index = {for (final (i, s) in symbols.indexed) s.name: i};
    final words = ByteData.sublistView(text.bytes);
    final sites = <(int, int)>[];
    void relocate(int at, String name, int kind, {bool relative = false}) {
      // ARM64 instruction relocation, 4 bytes wide, by symbol number.
      sites.add((
        at,
        kind << 28 | 0x0c000000 | (relative ? 1 << 24 : 0) | index[name]!,
      ));
    }

    for (final (:offset, :symbol) in text.calls) {
      if (text.symbols[symbol] case final target?) {
        bindArm64Branch(words, offset, target, symbol);
      } else {
        relocate(offset, '_$symbol', 2, relative: true);
      }
    }
    for (final (:offset, :symbol) in text.addresses) {
      relocate(offset, 'l.$symbol', 3, relative: true);
      relocate(offset + 4, 'l.$symbol', 4);
    }
    sites.sort((a, b) => b.$1.compareTo(a.$1));
    final out = ByteWriter(.little);
    for (final (at, bits) in sites) {
      out
        ..u32(at)
        ..u32(bits);
    }
    return out.finish();
  }

  Uint8List write() {
    for (final e in data.entries) {
      _data.align(8);
      _offsets[e.key] = _data.length;
      _data.bytes(e.value);
    }
    final entries = _symbols();
    final table = encodeSymbols(entries);
    final refs = _relocations(entries);
    final bytes = data.isEmpty ? text.bytes.length : _dataAt + _data.length;
    final refsAt = (_start + bytes + 7) & -8;
    final tableAt = refsAt + refs.length;
    final out = ByteWriter(.little)
      ..u32(0xfeedfacf)
      ..u32(0x0100000c)
      ..u32(0)
      ..u32(1)
      ..u32(4)
      ..u32(_commands)
      ..u32(0)
      ..u32(0);
    out
      ..u32(0x19)
      ..u32(72 + 80 * _sections)
      ..zeros(16)
      ..u64(0)
      ..u64(bytes)
      ..u64(_start)
      ..u64(bytes)
      ..u32(7)
      ..u32(7)
      ..u32(_sections)
      ..u32(0);
    out
      ..text('__text', 16)
      ..text('__TEXT', 16)
      ..u64(0)
      ..u64(text.bytes.length)
      ..u32(_start)
      ..u32(2)
      ..u32(refs.isEmpty ? 0 : refsAt)
      ..u32(refs.length ~/ 8)
      ..u32(0x80000400)
      ..zeros(12);
    if (data.isNotEmpty) {
      out
        ..text('__data', 16)
        ..text('__DATA', 16)
        ..u64(_dataAt)
        ..u64(_data.length)
        ..u32(_start + _dataAt)
        ..u32(3)
        ..zeros(24);
    }
    _tables(out, entries.length, tableAt, table.names.length);
    out.bytes(text.bytes);
    if (data.isNotEmpty) {
      out
        ..align(8)
        ..bytes(_data.finish());
    }
    out
      ..align(8)
      ..bytes(refs)
      ..bytes(table.symbols)
      ..bytes(table.names);
    return out.finish();
  }

  void _tables(ByteWriter out, int entries, int at, int names) {
    out
      ..u32(0x32)
      ..u32(24)
      ..u32(1)
      ..u32(11 << 16)
      ..u32(11 << 16)
      ..u32(0)
      ..u32(0x2)
      ..u32(24)
      ..u32(at)
      ..u32(entries)
      ..u32(at + entries * symbolBytes)
      ..u32(names)
      ..u32(0xb)
      ..u32(80)
      ..u32(0)
      ..u32(data.length)
      ..u32(data.length)
      ..u32(exports.length)
      ..u32(data.length + exports.length)
      ..u32(imports.length)
      ..zeros(48);
  }
}
