import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dartc_driver/dartc_driver.dart'
    show Fragment, TextSection, linkArm64Text;

import 'package:dartc_compiler/lir.dart'
    show buildIdSymbol, handlerSymbol, placesSymbol, stackMapSymbol, textSymbol;
import 'package:dartc_compiler/native.dart';

import 'stack_maps.dart';

/// How a symbol's address enters an instruction.
enum RelocationKind({final bool isCall = false}) {
  /// A 26-bit word displacement in `bl` of ARM64.
  call26(isCall: true),

  /// A page displacement in `adrp` of ARM64.
  page21(),

  /// The low 12 address bits in `add` of ARM64.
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

/// An object that exists from the start.
///
/// [references] gives the objects that its words at some offsets refer to.
final class EmittedObject(
  final Uint8List bytes,
  Map<int, String> references, {
  required final bool writable,
  Map<int, int> addends = const {},

  /// Whether a final Mach-O image can align this Dart constant to eight bytes.
  final bool packDartConstant = false,
}) {
  /// Byte offsets within the referred symbols, where nonzero.
  final Map<int, int> addends = .unmodifiable(addends);
  final Map<int, String> references = .unmodifiable(references);
}

/// Position-independent code before its final addresses are known.
final class EmittedCode(
  final Uint8List text,

  /// The offset of each function in [text].
  Map<String, int> functions,
  Iterable<Relocation> relocations, {

  /// Functions the system supplies, by their C names.
  Iterable<String> externals = const [],

  /// Constant bytes, each aligned to 16.
  Map<String, Uint8List> data = const {},

  /// Tables of 32-bit distances from the table to each function.
  Map<String, List<String>> tables = const {},

  /// Objects and writable bytes that exist from the start.
  Map<String, EmittedObject> objects = const {},

  /// What each call keeps alive, sorted by where it returns to.
  Iterable<StackMap> stackMaps = const [],

  /// Where calls that throw continue, sorted by where they return to.
  Iterable<ThrowTarget> throwTargets = const [],

  /// The functions that others see, by what they call them.
  Map<String, String> exports = const {},

  /// What runs it.
  final Architecture architecture = .arm64,

  /// The required alignment of the code and object sections.
  final int alignment = 16,

  /// Whether the program reads its build ID as a constant.
  final bool includesBuildId = false,
}) {
  /// 16 bytes identifying the program in image headers and at runtime.
  late final Uint8List buildId = identify(
    text,
    relocations,
    data: constants,
    tables: tables,
    objects: objects,
    alignment: alignment,
  ).asUnmodifiableView();

  /// The constants used to compute the ID, excluding the ID itself.
  final Map<String, Uint8List> constants = .unmodifiable(data);
  late final Map<String, Uint8List> data = includesBuildId
      ? Map.unmodifiable({...constants, buildIdSymbol: buildId})
      : constants;
  final Map<String, String> exports = .unmodifiable(exports);
  final List<ThrowTarget> throwTargets = .unmodifiable(throwTargets);
  final Map<String, EmittedObject> objects = .unmodifiable(objects);
  final List<StackMap> stackMaps = .unmodifiable(stackMaps);
  final Map<String, List<String>> tables = .unmodifiable(tables);
  final List<String> externals = .unmodifiable(externals);
  final Map<String, int> functions = .unmodifiable(functions);
  final List<Relocation> relocations = .unmodifiable(relocations);

  /// Hands the text of this object and the new functions to the output stage.
  /// Executables bind internal branches. Objects keep relocations for linking.
  EmittedCode including(
    Iterable<Fragment> fragments,
    Map<String, String> exported, {
    bool executable = false,
  }) {
    bool binds(Relocation r) =>
        executable && r.kind == .call26 && r.addend == 0;
    final section = TextSection(text, functions, [
      for (final r in relocations)
        if (binds(r)) (offset: r.offset, symbol: r.symbol),
    ]);
    final linked = executable
        ? linkArm64Text(section, fragments)
        : section.followedBy(fragments);
    return EmittedCode(
      linked.bytes,
      linked.symbols,
      [
        for (final r in relocations)
          if (!binds(r)) r,
        for (final (:offset, :symbol) in linked.calls)
          Relocation(offset, .call26, symbol),
        for (final (:offset, :symbol) in linked.addresses) ...[
          Relocation(offset, .page21, symbol),
          Relocation(offset + 4, .pageOffset12, symbol),
        ],
      ],
      externals: externals.where((name) => !linked.symbols.containsKey(name)),
      data: constants,
      tables: tables,
      objects: objects,
      stackMaps: stackMaps,
      throwTargets: throwTargets,
      exports: {...exports, ...exported},
      architecture: architecture,
      alignment: alignment,
      includesBuildId: includesBuildId,
    );
  }

  /// 16 bytes that identify a program by its code and data.
  ///
  /// Builds of the same program agree, whether or not they name functions for
  /// tools, like the build IDs of the official compiler.
  static Uint8List identify(
    Uint8List text,
    Iterable<Relocation> relocations, {
    required Map<String, Uint8List> data,
    required Map<String, List<String>> tables,
    required Map<String, EmittedObject> objects,
    int alignment = 16,
  }) {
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

    // Counts separate the collections, including empty ones.
    bytes(text);
    number(relocations.length);
    for (final Relocation(:offset, :kind, :symbol, addend: within)
        in relocations) {
      number(offset);
      number(kind.index | (within == 0 ? 0 : 0x80));
      name(symbol);
      if (within != 0) number(within);
    }
    number(data.length);
    data.forEach((key, value) {
      name(key);
      bytes(value);
    });
    number(tables.length);
    tables.forEach((key, functions) {
      name(key);
      number(functions.length);
      functions.forEach(name);
    });
    number(objects.length);
    objects.forEach((key, object) {
      name(key);
      bytes(object.bytes);
      number(
        (object.writable ? 1 : 0) |
            (object.addends.isEmpty ? 0 : 2) |
            (object.packDartConstant ? 4 : 0),
      );
      number(object.references.length);
      object.references.forEach((offset, target) {
        number(offset);
        name(target);
      });
      if (object.addends.isNotEmpty) {
        number(object.addends.length);
        object.addends.forEach((offset, within) {
          number(offset);
          number(within);
        });
      }
    });
    if (alignment != 16) number(alignment);
    out.close();
    return Uint8List.fromList(id.bytes.sublist(0, 16));
  }

  /// The functions in [functions], without the name of where code starts.
  Iterable<String> get functionNames =>
      functions.keys.where((name) => name != textSymbol);
}

/// What each part of [EmittedCode.data] that emitting adds is, by its name.
const emittedData = {
  stackMapSymbol: 'stack maps',
  handlerSymbol: 'where throws continue',
  placesSymbol: 'places in the source',
  buildIdSymbol: 'what identifies the program',
};
