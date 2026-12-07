import 'dart:convert';
import 'dart:typed_data';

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

/// A relocatable macOS ARM64 object with [fragments] in order. [exports]
/// gives the symbol of each function that C calls by its name. Calls between
/// the fragments are resolved here, so the object has no relocations.
Uint8List writeMachoObject(
  List<Fragment> fragments,
  Map<String, String> exports,
) {
  final offsets = <String, int>{};
  final text = BytesBuilder();
  for (final fragment in fragments) {
    offsets[fragment.symbol] = text.length;
    text.add(fragment.code);
  }
  final code = text.takeBytes();
  final words = ByteData.sublistView(code);
  for (final fragment in fragments) {
    for (final (:offset, :symbol) in fragment.calls) {
      final at = offsets[fragment.symbol]! + offset;
      bindArm64Branch(words, at, offsets[symbol]!, symbol);
    }
  }
  final names = exports.keys.toList()..sort();
  return _MachoObject(code, [
    for (final name in names) ('_$name', offsets[exports[name]]!),
  ]).write();
}

final class _MachoObject(
  final Uint8List text,
  final List<(String, int)> symbols,
) {
  static const _headerBytes = 32, _commandBytes = 72 + 80 + 24 + 24 + 80;

  Uint8List write() {
    final textOffset = _headerBytes + _commandBytes;
    final symbolOffset = _align(textOffset + text.length, 8);
    final names = BytesBuilder()..add([0x20, 0]);
    final table = _Writer();
    for (final (name, address) in symbols) {
      table
        ..u32(names.length)
        ..u8(0x0f) // Defined in a section, external.
        ..u8(1)
        ..u16(0)
        ..u64(address);
      names
        ..add(utf8.encode(name))
        ..addByte(0);
    }
    while (names.length % 8 != 0) {
      names.addByte(0);
    }
    final out = _Writer()
      ..u32(0xfeedfacf)
      ..u32(0x0100000c) // ARM64.
      ..u32(0)
      ..u32(1) // An object.
      ..u32(4)
      ..u32(_commandBytes)
      ..u32(0)
      ..u32(0);
    _segment(out, textOffset);
    out
      ..u32(0x32) // LC_BUILD_VERSION: macOS 11, no tools.
      ..u32(24)
      ..u32(1)
      ..u32(11 << 16)
      ..u32(11 << 16)
      ..u32(0)
      ..u32(0x2) // LC_SYMTAB.
      ..u32(24)
      ..u32(symbolOffset)
      ..u32(symbols.length)
      ..u32(symbolOffset + table.length)
      ..u32(names.length)
      ..u32(0xb) // LC_DYSYMTAB: only external definitions.
      ..u32(80)
      ..u32(0)
      ..u32(0)
      ..u32(0)
      ..u32(symbols.length)
      ..u32(symbols.length)
      ..u32(0)
      ..zeros(48)
      ..bytes(text)
      ..zeros(symbolOffset - textOffset - text.length)
      ..bytes(table.finish())
      ..bytes(names.takeBytes());
    return out.finish();
  }

  void _segment(_Writer out, int textOffset) {
    out
      ..u32(0x19) // LC_SEGMENT_64, without a name.
      ..u32(72 + 80)
      ..zeros(16)
      ..u64(0)
      ..u64(text.length)
      ..u64(textOffset)
      ..u64(text.length)
      ..u32(7)
      ..u32(7)
      ..u32(1)
      ..u32(0)
      ..name('__text')
      ..name('__TEXT')
      ..u64(0)
      ..u64(text.length)
      ..u32(textOffset)
      ..u32(2) // Aligned to four bytes.
      ..u32(0)
      ..u32(0)
      ..u32(0x80000400) // Only instructions.
      ..zeros(12);
  }

  static int _align(int value, int alignment) =>
      (value + alignment - 1) & -alignment;
}

final class _Writer() {
  final _bytes = BytesBuilder();
  final _word = ByteData(8);

  int get length => _bytes.length;

  void u8(int value) => _bytes.addByte(value);

  void u16(int value) {
    _word.setUint16(0, value, .little);
    _bytes.add(_word.buffer.asUint8List(0, 2));
  }

  void u32(int value) {
    _word.setUint32(0, value, .little);
    _bytes.add(_word.buffer.asUint8List(0, 4));
  }

  void u64(int value) {
    _word.setUint64(0, value, .little);
    _bytes.add(_word.buffer.asUint8List(0, 8));
  }

  void zeros(int count) => _bytes.add(Uint8List(count));

  void bytes(List<int> value) => _bytes.add(value);

  /// [value] in a field of 16 bytes.
  void name(String value) =>
      _bytes.add(Uint8List(16)..setAll(0, ascii.encode(value)));

  Uint8List finish() => _bytes.takeBytes();
}
