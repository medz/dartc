import 'dart:math' show max;
import 'dart:typed_data';

import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_linker/dartc_linker.dart';
import 'package:dartc_object/bytes.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/macho_symbols.dart';

import 'format/exports.dart';
import 'format/fixups.dart';
import 'format/image.dart';
import 'format/layout.dart';
import 'format/link_tables.dart';
import 'format/macho_commands.dart';

const _base = 0x100000000;

/// The contents of an image, before addresses are filled in.
final class _Contents(final NativeObject code, final MachoKind kind) {
  late final constants = code.constants;
  late final constObjects = code.readOnly;
  late final data = code.data;
  late final backedBytes = () {
    final rounded = pageAlign(code.initializedBytes(inPlace: true));
    return rounded < data.bytes.length ? rounded : data.bytes.length;
  }();
  late final layout = () {
    final hasImports = code.externals.isNotEmpty;
    final hasFixups =
        hasImports ||
        constObjects.pointers.isNotEmpty ||
        data.pointers.isNotEmpty;
    final end = commandsEnd(
      kind,
      hasConstants: constants.bytes.isNotEmpty,
      hasImports: hasImports,
      hasConstObjects: constObjects.bytes.isNotEmpty,
      hasInitializedData: backedBytes != 0,
      hasBss: backedBytes < data.memoryBytes,
      hasFixups: hasFixups,
    );
    return MachoLayout(
      // Bundlers rewrite LC_ID_DYLIB with an install path up to MAXPATHLEN.
      textOffset: aligned(
        end + (kind is MachoLibrary ? 1024 : 0),
        max(16, code.alignment),
      ),
      constantAlignment: max(16, constants.alignment),
      objectAlignment: constObjects.alignment,
      dataAlignment: max(16, data.alignment),
      codeBytes: code.text.bytes.length,
      importCount: code.externals.length,
      constantBytes: constants.bytes.length,
      constObjectBytes: constObjects.bytes.length,
      dataBytes: data.memoryBytes,
      dataFileBytes: backedBytes,
      hasFixups: hasFixups,
      hasZeroPage: kind is MachoExecutable,
    );
  }();

  /// Where each symbol is, from the base address.
  late final symbols = code.addresses(
    textAt: layout.textOffset,
    stubsAt: layout.stubsOffset,
    stubBytes: arm64StubBytes,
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

  /// The segments with fixups, linked.
  late final fixed = [
    if (layout.hasDataConst)
      FixedSegment(
        number: layout.firstData,
        offset: layout.dataConstOffset,
        bytes:
            (ByteWriter(.little)
                  ..zeros(layout.constObjectsOffset - layout.dataConstOffset)
                  ..bytes(constObjects.bytes)
                  ..align(pageBytes))
                .finish(),
        fixups: {
          for (var i = 0; i < layout.importCount; i++) i * 8: Bind(i),
          ...references(
            constObjects,
            layout.constObjectsOffset - layout.dataConstOffset,
          ),
        },
      )..link(pageBytes),
    if (backedBytes != 0)
      FixedSegment(
        number: layout.firstData + (layout.hasDataConst ? 1 : 0),
        offset: layout.dataOffset,
        bytes:
            (ByteWriter(.little)
                  ..bytes(Uint8List.sublistView(data.bytes, 0, backedBytes))
                  ..align(pageBytes))
                .finish(),
        fixups: references(data, 0),
      )..link(pageBytes),
  ];

  /// The loader's table of fixups.
  late final table = layout.hasFixups
      ? fixupTable(
          code.externals,
          [
            for (final segment in fixed)
              if (segment.fixups.isNotEmpty) segment,
          ],
          segments: layout.segments,
          pageBytes: pageBytes,
        )
      : Uint8List(0);
}

/// Builds a signed macOS ARM64 executable.
///
/// [entry] takes the number of arguments and their address, if anything; the
/// low 8 bits of its result become the process exit code. [identifier] names
/// the program in its signature. External functions are bound to the system
/// library when it starts. With [namesFunctions], tools like profilers find the
/// name of every function.
Uint8List linkMacho(
  NativeObject code, {
  required String entry,
  required String identifier,
  bool namesFunctions = false,
}) => _link(
  code.forEntry(entry),
  MachoExecutable(entry),
  identifier,
  namesFunctions,
);

/// Builds a signed macOS ARM64 library that programs load as [name].
Uint8List linkMachoLibrary(
  NativeObject code, {
  required String name,
  required String identifier,
  bool namesFunctions = false,
}) => _link(code, MachoLibrary(name), identifier, namesFunctions);

Uint8List _link(
  NativeObject code,
  MachoKind kind,
  String identifier,
  bool namesFunctions,
) {
  final contents = _Contents(code, kind);
  final layout = contents.layout, symbols = contents.symbols;
  final constants = code.linkedConstants(symbols);
  final text = code.linkedText(layout.textOffset, symbols);
  final entry = switch (kind) {
    MachoExecutable(:final entry) =>
      symbols[entry] ?? (throw ImageError('No entry function $entry.')),
    MachoLibrary() => 0,
  };
  final stubs = arm64Stubs(
    code.externals,
    layout.stubsOffset,
    layout.dataConstOffset,
  );
  final base = kind is MachoExecutable ? _base : 0;
  final links = _linkTables(contents, code, base, namesFunctions);
  return writeMachoImage(
    kind: kind,
    layout: layout,
    links: links,
    base: base,
    entryOffset: entry,
    uuid: code.buildId,
    identifier: identifier,
    text: text,
    stubs: stubs,
    constants: constants,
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
