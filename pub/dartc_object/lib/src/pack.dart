part of '../dartc_object.dart';

int aligned(int value, int alignment) => (value + alignment - 1) & -alignment;

/// One symbol's bytes and pointer slots. A symbol may need more space
/// before the next address than its payload occupies.
final class DataFragment(
  final Uint8List bytes,
  final Map<int, String> references, {
  required final bool writable,
  final int alignment = 16,
  final int spacing = 0,
});

/// A signed word holding the distance between two symbols.
typedef SymbolDifference = ({int offset, String base, String target});

/// A section's symbol definitions and relocation sites are all byte offsets
/// from its start. Its zero-filled tail takes no space in the input.
final class DataSection._(
  final Uint8List bytes,
  final Map<String, int> offsets,
  final int alignment, {
  final Map<int, String> pointers = const {},
  final List<SymbolDifference> differences = const [],
  final int zeroBytes = 0,
}) {
  int get memoryBytes => bytes.length + zeroBytes;
  Uint8List get contents =>
      zeroBytes == 0 ? bytes : (Uint8List(memoryBytes)..setAll(0, bytes));

  factory _constants(
    Map<String, Uint8List> data,
    Map<String, List<String>> tables,
    int alignment,
    String? id,
  ) {
    final out = BytesBuilder(copy: false), offsets = <String, int>{};
    final differences = <SymbolDifference>[];
    void start(String name) {
      out.add(Uint8List(-out.length % alignment));
      offsets[name] = out.length;
    }

    data.forEach((name, bytes) {
      start(name);
      out.add(bytes);
    });
    if (id != null) {
      start(id);
      out.add(Uint8List(16));
    }
    tables.forEach((base, functions) {
      start(base);
      for (final (i, target) in functions.indexed) {
        differences.add((
          offset: out.length + i * 4,
          base: base,
          target: target,
        ));
      }
      out.add(Uint8List(functions.length * 4));
    });
    return DataSection._(
      out.toBytes(),
      offsets,
      alignment,
      differences: differences,
    );
  }

  factory _pack(
    Map<String, DataFragment> fragments, {
    required bool writable,
    Map<String, int> zeroFill = const {},
  }) {
    final offsets = <String, int>{}, pointers = <int, String>{};
    final out = BytesBuilder(copy: false);
    var next = 0, alignment = 8;
    for (final MapEntry(:key, value: part) in fragments.entries) {
      if (part.writable != writable) continue;
      if (alignment < part.alignment) alignment = part.alignment;
      final at = aligned(next > out.length ? next : out.length, part.alignment);
      offsets[key] = at;
      out
        ..add(Uint8List(at - out.length))
        ..add(part.bytes);
      next = at + part.spacing;
      part.references.forEach((word, symbol) => pointers[at + word] = symbol);
    }
    var end = out.length;
    zeroFill.forEach((name, bytes) {
      offsets[name] = end;
      end += bytes;
    });
    return DataSection._(
      out.toBytes(),
      offsets,
      alignment,
      pointers: pointers,
      zeroBytes: end - out.length,
    );
  }
}
