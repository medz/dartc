import 'dart:math' show max;
import 'dart:typed_data';

import 'package:dartc_linker/dartc_linker.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/macho_symbols.dart';

import 'format/code_signature.dart';
import 'format/exports.dart';
import 'format/fixups.dart';
import 'format/image.dart';
import 'format/layout.dart';
import 'format/link_tables.dart';
import 'format/places.dart';

const _base = 0x100000000;

/// The contents of an image, before addresses are filled in.
final class _Contents(
  final NativeObject code,
  final MachoMachine machine,
  final MachoKind kind,
) {
  late final constants = code.constants;
  late final constObjects = code.readOnly;
  late final data = code.data;
  late final backedBytes = () {
    final rounded = machine.pageAlign(code.initializedBytes(inPlace: true));
    return rounded < data.bytes.length ? rounded : data.bytes.length;
  }();
  late final layout = MachoLayout(
    machine: machine,
    kind: kind,
    textAlignment: max(16, max(code.alignment, code.text.alignment)),
    constantAlignment: max(16, constants.alignment),
    objectAlignment: constObjects.alignment,
    dataAlignment: max(16, data.alignment),
    codeBytes: code.text.bytes.length,
    importCount: code.externals.length,
    constantBytes: constants.bytes.length,
    constObjectBytes: constObjects.bytes.length,
    dataBytes: data.memoryBytes,
    dataFileBytes: backedBytes,
    hasPointers: constObjects.pointers.isNotEmpty || data.pointers.isNotEmpty,
  );

  /// Where each symbol is, from the base address.
  late final symbols = code.addresses(
    textAt: layout.textOffset,
    stubsAt: layout.stubsOffset,
    stubBytes: machine.stubBytes,
    constantsAt: layout.constantsOffset,
    objectsAt: layout.constObjectsOffset,
    dataAt: layout.dataOffset,
  );

  Map<int, Fixup> references(DataSection section, int start) => {
    for (final MapEntry(key: at, value: target) in section.pointers.entries)
      start + at: switch (code.importNumbers[target]) {
        final index? => Bind(index),
        null => Rebase(symbolAddress(symbols, target)),
      },
  };

  /// The segments with fixups.
  late final fixed = [
    if (layout.hasDataConst && layout.fixups != .bindings)
      FixedSegment(
        number: layout.firstData,
        offset: layout.dataConstOffset,
        prefix: layout.constObjectsOffset - layout.dataConstOffset,
        bytes: constObjects.bytes,
        fixups: {
          for (var i = 0; i < layout.importCount; i++) i * 8: Bind(i),
          ...references(
            constObjects,
            layout.constObjectsOffset - layout.dataConstOffset,
          ),
        },
      ),
    if (backedBytes != 0)
      FixedSegment(
        number: layout.firstData + (layout.hasDataConst ? 1 : 0),
        offset: layout.dataOffset,
        bytes: Uint8List.sublistView(data.bytes, 0, backedBytes),
        fixups: references(data, 0),
      ),
  ];

  /// The loader's table of fixups.
  late final table = switch (layout.fixups) {
    .bindings => bindImports(code.externals, layout.firstData),
    .chains => fixupTable(
      code.externals,
      [
        for (final segment in fixed)
          if (segment.fixups.isNotEmpty) segment,
      ],
      segments: layout.segments,
      pageBytes: machine.pageBytes,
    ),
    .none => Uint8List(0),
  };
}

/// Builds a signed macOS executable for [machine].
///
/// [entry] takes the number of arguments and their address, if anything; the
/// low 8 bits of its result become the process exit code. [identifier] names
/// the program in its signature. External functions are bound to the system
/// library when it starts. With [namesFunctions], tools like profilers find the
/// name of every function.
ByteImage linkMacho(
  NativeObject code,
  MachoMachine machine, {
  required String entry,
  required String identifier,
  bool namesFunctions = false,
  OverlayOutput? overlays,
  LinkedOutput? onLinked,
}) => _link(
  code.forEntry(entry),
  machine,
  MachoExecutable(entry),
  identifier,
  namesFunctions,
  overlays,
  onLinked,
);

/// Builds a signed macOS library for [machine] that programs load as [name].
Uint8List linkMachoLibrary(
  NativeObject code,
  MachoMachine machine, {
  required String name,
  required String identifier,
  bool namesFunctions = false,
}) =>
    _link(code, machine, MachoLibrary(name), identifier, namesFunctions).bytes;

ByteImage _link(
  NativeObject code,
  MachoMachine machine,
  MachoKind kind,
  String identifier,
  bool namesFunctions, [
  OverlayOutput? overlays,
  LinkedOutput? onLinked,
]) {
  final contents = _Contents(code, machine, kind);
  final layout = contents.layout, symbols = contents.symbols;
  overlays?.call(code, code.linkedOverlays(symbols));
  final entry = switch (kind) {
    MachoExecutable(:final entry) =>
      symbols[entry] ?? (throw ImageError('No entry function $entry.')),
    MachoLibrary() => 0,
  };
  final stubs = machine.stubs(
    code.externals,
    layout.stubsOffset,
    layout.dataConstOffset,
  );
  final base = kind is MachoExecutable ? _base : 0;
  final links = _linkTables(contents, code, base, namesFunctions);
  onLinked?.call((
    object: code,
    addresses: symbols,
    places: MachoPlaces.of(
      layout,
      contents.fixed.firstOrNull,
      signatureOffset: signatureStart(layout, links),
      identifier: identifier,
    ),
  ));
  return writeMachoImage(
    layout: layout,
    links: links,
    base: base,
    entryOffset: entry,
    code: code,
    symbols: symbols,
    identifier: identifier,
    stubs: stubs,
    segments: contents.fixed,
  );
}

/// The tables that the dynamic linker and other tools read: what is exported,
/// and the names of functions [namesFunctions] if so.
LinkTables _linkTables(
  _Contents contents,
  NativeObject code,
  int base,
  bool namesFunctions,
) {
  final symbols = contents.symbols;
  final exported = {
    for (final MapEntry(key: name, value: function) in code.exports.entries)
      '_$name': symbols[function]!,
  };
  final local = [
    if (namesFunctions)
      for (final name in code.functionNames)
        (
          name: name,
          section: 1,
          address: base + symbols[name]!,
          isExternal: false,
        ),
  ];
  return LinkTables(
    contents.table,
    exportTable(exported),
    encodeSymbols([
      ...local,
      for (final MapEntry(key: name, value: address) in exported.entries)
        (name: name, section: 1, address: base + address, isExternal: true),
    ]),
    local.length + exported.length,
    localCount: local.length,
  );
}

/// Signs [file], which a program maps while it runs. Its first [textBytes]
/// bytes are code.
Uint8List signCode(
  ByteImage file,
  MachoMachine machine, {
  required String identifier,
  required int textBytes,
}) => ByteImage(
  signedSections(
    file,
    identifier: identifier,
    machine: machine,
    textBytes: textBytes,
    isMain: false,
  ),
  file.length + codeSignatureSize(file.length, identifier, machine),
).bytes;
