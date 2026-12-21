part of '../dartc_object.dart';

/// How a symbol's address enters an instruction.
enum RelocationKind({final bool isCall = false}) {
  /// A 26-bit word displacement in `b` or `bl` of ARM64.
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
///
/// An ELF image runs [finalizer], a function in [text], when it is unloaded
/// or its process exits. Mach-O has no such entry, so its code registers
/// the function itself.
final class NativeObject._(
  final TextSection text,
  final DataSection _constants,
  final DataSection readOnly,
  final DataSection data,
  Iterable<String> imports,
  final Map<String, String> exports,
  final String? finalizer,
  final String? _buildIdSymbol,
  final String? _textSymbol,
  final int alignment, [
  final int? _entry,
]) {
  new(
    TextSection text, {
    Iterable<String> externals = const [],
    Map<String, Uint8List> constants = const {},
    Map<String, List<String>> tables = const {},
    Map<String, DataFragment> objects = const {},
    Map<String, int> zeroFill = const {},
    Map<String, String> exports = const {},
    String? finalizer,
    String? buildIdSymbol,
    String? textSymbol,
    int alignment = 16,
  }) : this._(
         text,
         DataSection._constants(
           constants,
           tables,
           alignment,
           buildIdSymbol,
           text._pages.alignments,
         ),
         DataSection._pack(objects, text._pages.alignments, writable: false),
         DataSection._pack(
           objects,
           text._pages.alignments,
           writable: true,
           zeroFill: zeroFill,
         ),
         externals,
         .unmodifiable(exports),
         _finalizer(text.finalizer, finalizer),
         buildIdSymbol,
         textSymbol,
         alignment,
       );

  /// Use local definitions for both calls and data pointers.
  final List<String> externals = .unmodifiable(
    imports.where(
      (name) =>
          !text.symbols.containsKey(name) &&
          !_constants.offsets.containsKey(name) &&
          !readOnly.offsets.containsKey(name) &&
          !data.offsets.containsKey(name),
    ),
  );

  Iterable<String> get functionNames =>
      text.symbols.keys.where((name) => name != _textSymbol);

  /// An external linker cannot carry a low offset into the ADRP. This
  /// also checks references added by [including] after data was packed.
  void checkPageOffsets() {
    final pages = text._pages;
    if (pages.unencodable case final symbol?) {
      throw ImageError('Cannot encode a shared ARM64 page for $symbol.');
    }
    for (final MapEntry(key: name, value: boundary)
        in pages.alignments.entries) {
      final local = [_constants, readOnly, data].any((section) {
        final at = section.offsets[name];
        return at != null &&
            section.alignment >= boundary &&
            at % boundary == 0;
      });
      if (!local) {
        throw ImageError(
          'Cannot guarantee $boundary-byte alignment for $name.',
        );
      }
    }
  }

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
  /// The new constants can need a larger alignment than the others.
  NativeObject including(
    Iterable<Fragment> functions, {
    Iterable<String> imports = const [],
    Map<String, int> zeroFill = const {},
    Map<String, Uint8List> constants = const {},
    int? constantAlignment,
  }) {
    if (functions.isEmpty &&
        imports.isEmpty &&
        zeroFill.isEmpty &&
        constants.isEmpty) {
      return this;
    }
    final section = functions.isEmpty
        ? text
        : TextSection.assemble(functions, prefix: text);
    return _withText(
      section,
      imports: imports.isEmpty ? externals : {...externals, ...imports},
      constants: constants.isEmpty
          ? null
          : DataSection._constants(
              constants,
              const {},
              constantAlignment ?? alignment,
              null,
              section._pages.alignments,
              prefix: _constants,
            ),
      storage: zeroFill.isEmpty
          ? null
          : data._extend(zeroFill, section._pages.alignments),
    );
  }

  /// The image and its embedded identity must agree on the entry point.
  NativeObject forEntry(String name) => _withText(
    text,
    entry: text.symbols[name] ?? (throw ImageError('No entry function $name.')),
  );

  NativeObject _withText(
    TextSection section, {
    int? entry,
    Iterable<String>? imports,
    DataSection? storage,
    DataSection? constants,
  }) => NativeObject._(
    section,
    constants ?? _constants,
    readOnly,
    storage ?? data,
    imports ?? externals,
    exports,
    finalizer,
    _buildIdSymbol,
    _textSymbol,
    alignment,
    entry,
  );

  /// The imports and the subset needing a local branch stub, in file order.
  late final Map<String, int> importNumbers = .unmodifiable({
    for (final (i, name) in externals.indexed) name: i,
  });
  late final taken = () {
    final stubs = <String, int>{};
    for (final Relocation(:kind, :symbol) in text.relocations) {
      if (!kind.isCall && importNumbers.containsKey(symbol)) {
        stubs[symbol] ??= stubs.length;
      }
    }
    return Map<String, int>.unmodifiable(stubs);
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

    number(alignment);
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
    if (finalizer != null) name(finalizer!);
    if (_entry != null) number(_entry);
    out.close();
    return Uint8List.fromList(id.bytes.sublist(0, 16));
  }
}
