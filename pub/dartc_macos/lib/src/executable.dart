import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_object/bytes.dart';
import 'package:dartc_object/dartc_object.dart';

import '../format.dart';

/// Writes an LC_MAIN executable directly from the native linker's text, data
/// and remaining import and address relocations. No Dart object layout enters.
/// The first [zeroFill] symbol starts a page.
Uint8List writeCommandImage(
  TextSection text, {
  required String entry,
  required List<String> imports,
  required Map<String, Uint8List> constants,
  required Map<String, int> zeroFill,
  required String identifier,
  required bool namesFunctions,
}) {
  final data = ByteWriter(.little), offsets = <String, int>{};
  for (final e in constants.entries) {
    data.align(8);
    offsets[e.key] = data.length;
    data.bytes(e.value);
  }
  final bss = <String, int>{};
  var bytes = 0;
  for (final e in zeroFill.entries) {
    bss[e.key] = bytes;
    bytes += e.value;
  }
  final kind = MachoExecutable(entry);
  final layout = _layout(
    kind,
    text.bytes.length,
    imports.length,
    data.length,
    bytes,
  );
  final addresses = {
    for (final e in text.symbols.entries) e.key: layout.textOffset + e.value,
    for (final e in offsets.entries) e.key: layout.constantsOffset + e.value,
    for (final e in bss.entries) e.key: layout.dataOffset + e.value,
    for (final (i, name) in imports.indexed)
      name: layout.stubsOffset + i * arm64StubBytes,
  };
  final machine = _relocate(text, layout.textOffset, addresses);
  final stubs = arm64Stubs(imports, layout.stubsOffset, layout.dataConstOffset);
  final (fixed, fixups) = _bindings(layout, imports);
  const base = 0x100000000;
  final names = <MachoSymbol>[
    if (namesFunctions)
      for (final name in text.symbols.keys)
        (
          name: name,
          section: 1,
          address: base + addresses[name]!,
          isExternal: false,
        ),
  ];
  final links = LinkTables(
    fixups,
    Uint8List(0),
    encodeSymbols(names),
    names.length,
    localCount: names.length,
  );
  final rodata = data.finish();
  return writeMachoImage(
    kind: kind,
    layout: layout,
    links: links,
    base: base,
    entryOffset: addresses[entry]!,
    identifier: identifier,
    uuid: _identity(addresses[entry]!, machine, rodata, bytes, fixups),
    text: machine,
    stubs: stubs,
    constants: rodata,
    segments: fixed,
  );
}

Uint8List _identity(
  int entry,
  Uint8List machine,
  Uint8List rodata,
  int bytes,
  Uint8List fixups,
) {
  final identity = ByteWriter(.little)
    ..u64(entry)
    ..u64(machine.length)
    ..bytes(machine)
    ..u64(rodata.length)
    ..bytes(rodata)
    ..u64(bytes)
    ..bytes(fixups);
  return Uint8List.fromList(
    sha256.convert(identity.finish()).bytes.sublist(0, 16),
  );
}

MachoLayout _layout(
  MachoKind kind,
  int codeBytes,
  int imports,
  int constantBytes,
  int bssBytes,
) {
  final header = commandsEnd(
    kind,
    hasConstants: constantBytes != 0,
    hasImports: imports != 0,
    hasConstObjects: false,
    hasInitializedData: false,
    hasBss: bssBytes != 0,
    hasFixups: imports != 0,
  );
  return MachoLayout(
    textOffset: align16(header),
    codeBytes: codeBytes,
    importCount: imports,
    constantBytes: constantBytes,
    constObjectBytes: 0,
    dataBytes: bssBytes,
    dataFileBytes: 0,
    hasFixups: imports != 0,
    hasZeroPage: true,
  );
}

(List<FixedSegment>, Uint8List) _bindings(
  MachoLayout layout,
  List<String> imports,
) {
  final fixed = [
    if (imports.isNotEmpty)
      FixedSegment(
        number: layout.firstData,
        offset: layout.dataConstOffset,
        bytes: Uint8List(pageAlign(layout.slotsBytes)),
        fixups: {for (var i = 0; i < imports.length; i++) i * 8: Bind(i)},
      )..link(pageBytes),
  ];
  final fixups = imports.isEmpty
      ? Uint8List(0)
      : fixupTable(
          imports,
          fixed,
          segments: layout.segments,
          pageBytes: pageBytes,
        );
  return (fixed, fixups);
}

Uint8List _relocate(TextSection text, int start, Map<String, int> addresses) {
  final bytes = Uint8List.fromList(text.bytes);
  final words = ByteData.sublistView(bytes);
  for (final site in text.calls) {
    bindArm64Branch(
      words,
      site.offset,
      addresses[site.symbol]! - start,
      site.symbol,
    );
  }
  for (final site in text.addresses) {
    final at = site.offset, target = addresses[site.symbol]!;
    words.setUint32(
      at,
      words.getUint32(at, .little) |
          arm64PageField(start + at, target, site.symbol),
      .little,
    );
    for (final low in site.lows) {
      words.setUint32(
        low,
        arm64LowField(words.getUint32(low, .little), target),
        .little,
      );
    }
  }
  return bytes;
}
