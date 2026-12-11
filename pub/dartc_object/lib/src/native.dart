part of '../dartc_object.dart';

/// How a symbol's address enters an instruction.
enum RelocationKind({final bool isCall = false}) {
  /// A 26-bit word displacement in `bl` of ARM64.
  call26(isCall: true),

  /// A page displacement in `adrp` of ARM64.
  page21(),

  /// Low address bits in an ARM64 ADD or scaled load or store.
  pageOffset12(),

  /// The distance from the end of an x64 instruction, at its end.
  call32(isCall: true),
  relative32(),
}

/// An instruction at [offset] awaiting the address of [symbol].
final class Relocation(
  final int offset,
  final RelocationKind kind,
  final String symbol, [
  final int addend = 0,
]);

/// An in-memory object shared by file writers and final linkers. Only the
/// section assembler needs to know which fragments supplied its bytes.
final class NativeObject._(
  final TextSection text,
  final DataSection _constants,
  final DataSection readOnly,
  final DataSection data,
  final List<String> externals,
  final Map<String, String> exports,
  final String? _buildIdSymbol,
  final String? _textSymbol,
  final int alignment,
) {
  new(
    TextSection text, {
    Iterable<String> externals = const [],
    Map<String, Uint8List> constants = const {},
    Map<String, List<String>> tables = const {},
    Map<String, DataFragment> objects = const {},
    Map<String, int> zeroFill = const {},
    Map<String, String> exports = const {},
    String? buildIdSymbol,
    String? textSymbol,
    int alignment = 16,
  }) : this._(
         text,
         DataSection._constants(constants, tables, alignment, buildIdSymbol),
         DataSection._pack(objects, writable: false),
         DataSection._pack(objects, writable: true, zeroFill: zeroFill),
         .unmodifiable(externals),
         .unmodifiable(exports),
         buildIdSymbol,
         textSymbol,
         alignment,
       );

  Iterable<String> get functionNames =>
      text.symbols.keys.where((name) => name != _textSymbol);

  late final Uint8List buildId = _identify().asUnmodifiableView();
  late final DataSection constants = () {
    final section = _constants;
    if (_buildIdSymbol == null) return section;
    final bytes = Uint8List.fromList(section.bytes)
      ..setAll(section.offsets[_buildIdSymbol]!, buildId);
    return DataSection._(
      bytes,
      section.offsets,
      section.alignment,
      differences: section.differences,
    );
  }();

  /// Add definitions in compilation order and drop the imports they satisfy.
  NativeObject including(Iterable<Fragment> functions) {
    if (functions.isEmpty) return this;
    final section = TextSection.assemble(functions, prefix: text);
    return NativeObject._(
      section,
      _constants,
      readOnly,
      data,
      [
        for (final name in externals)
          if (!section.symbols.containsKey(name)) name,
      ],
      exports,
      _buildIdSymbol,
      _textSymbol,
      alignment,
    );
  }

  /// The imports and the subset needing a local branch stub, in file order.
  late final importNumbers = {
    for (final (i, name) in externals.indexed) name: i,
  };
  late final taken = () {
    final stubs = <String, int>{};
    for (final Relocation(:kind, :symbol) in text.relocations) {
      if (!kind.isCall && importNumbers.containsKey(symbol)) {
        stubs[symbol] ??= stubs.length;
      }
    }
    return stubs;
  }();

  /// The 16-byte identity is independent of optional profiling symbols.
  Uint8List _identify() {
    late Digest id;
    final out = sha256.startChunkedConversion(
      ChunkedConversionSink.withCallback((values) => id = values.single),
    );
    final word = ByteData(8), encoded = word.buffer.asUint8List();
    void number(int value) {
      word.setUint64(0, value);
      out.add(encoded);
    }

    void bytes(List<int> value) {
      number(value.length);
      out.add(value);
    }

    void name(String value) => bytes(utf8.encode(value));

    void definitions(Map<String, int> symbols) {
      number(symbols.length);
      symbols.forEach((symbol, at) {
        name(symbol);
        number(at);
      });
    }

    bytes(text.bytes);
    definitions(text.symbols);
    number(text.relocations.length);
    for (final Relocation(:offset, :kind, :symbol, :addend)
        in text.relocations) {
      number(offset);
      number(kind.index);
      name(symbol);
      number(addend);
    }
    for (final section in [_constants, readOnly, data]) {
      bytes(section.bytes);
      number(section.memoryBytes);
      number(section.alignment);
      definitions(section.offsets);
      number(section.pointers.length);
      section.pointers.forEach((at, target) {
        number(at);
        name(target);
      });
      number(section.differences.length);
      for (final (:offset, :base, :target) in section.differences) {
        number(offset);
        name(base);
        name(target);
      }
    }
    number(externals.length);
    externals.forEach(name);
    number(exports.length);
    exports.forEach((symbol, target) {
      name(symbol);
      name(target);
    });
    out.close();
    return Uint8List.fromList(id.bytes.sublist(0, 16));
  }
}
