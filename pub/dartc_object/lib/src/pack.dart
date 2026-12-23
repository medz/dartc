part of '../dartc_object.dart';

int aligned(int value, int alignment) => (value + alignment - 1) & -alignment;

void _checkAlignment(int value) {
  if (value <= 0 || value & (value - 1) != 0) {
    throw ImageError('Alignment must be a power of two, got $value.');
  }
}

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
  Uint8List bytes,
  Map<String, int> offsets,
  final int alignment, {
  Map<int, String> pointers = const {},
  List<SymbolDifference> differences = const [],
  final int zeroBytes = 0,
  int next = 0,
}) {
  final int _next = next;
  final Uint8List bytes = bytes.asUnmodifiableView();
  final Map<String, int> offsets = .unmodifiable(offsets);
  final Map<int, String> pointers = .unmodifiable(pointers);
  final List<SymbolDifference> differences = .unmodifiable(differences);

  int get memoryBytes => bytes.length + zeroBytes;
  Uint8List get contents =>
      zeroBytes == 0 ? bytes : (Uint8List(memoryBytes)..setAll(0, bytes));

  /// Append word-aligned storage without moving any existing address.
  DataSection _extend(Map<String, int> zeroFill, Map<String, int> alignments) {
    var boundary = alignment;
    final symbols = {...offsets};
    var end = max(_next, memoryBytes);
    zeroFill.forEach((name, length) {
      final required = max(8, alignments[name] ?? 1);
      boundary = max(boundary, required);
      end = aligned(end, required);
      symbols[name] = end;
      end += length;
    });
    return DataSection._(
      bytes,
      symbols,
      boundary,
      pointers: pointers,
      differences: differences,
      zeroBytes: end - bytes.length,
    );
  }

  factory _constants(
    Map<String, Uint8List> data,
    Map<String, List<String>> tables,
    int alignment,
    String? id,
    Map<String, int> alignments, {
    DataSection? prefix,
  }) {
    _checkAlignment(alignment);
    final out = BytesBuilder(copy: false);
    if (prefix != null) out.add(prefix.bytes);
    final offsets = <String, int>{...?prefix?.offsets};
    final differences = <SymbolDifference>[...?prefix?.differences];
    var boundary = prefix?.alignment ?? alignment;
    void start(String name) {
      final required = max(alignment, alignments[name] ?? 1);
      boundary = max(boundary, required);
      out.add(Uint8List(-out.length % required));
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
      boundary,
      differences: differences,
    );
  }

  factory _pack(
    Map<String, DataFragment> fragments,
    Map<String, int> alignments, {
    required bool writable,
    Map<String, int> zeroFill = const {},
  }) {
    final offsets = <String, int>{}, pointers = <int, String>{};
    final out = BytesBuilder(copy: false);
    var next = 0, alignment = 8;
    for (final MapEntry(:key, value: part) in fragments.entries) {
      if (part.writable != writable) continue;
      _checkAlignment(part.alignment);
      final boundary = max(part.alignment, alignments[key] ?? 1);
      alignment = max(alignment, boundary);
      final at = aligned(max(next, out.length), boundary);
      offsets[key] = at;
      out
        ..add(Uint8List(at - out.length))
        ..add(part.bytes);
      next = at + part.spacing;
      part.references.forEach((word, symbol) => pointers[at + word] = symbol);
    }
    var end = zeroFill.isEmpty ? out.length : max(next, out.length);
    zeroFill.forEach((name, bytes) {
      final boundary = max(8, alignments[name] ?? 1);
      alignment = max(alignment, boundary);
      end = aligned(end, boundary);
      offsets[name] = end;
      end += bytes;
    });
    return DataSection._(
      out.toBytes(),
      offsets,
      alignment,
      pointers: pointers,
      zeroBytes: end - out.length,
      next: next,
    );
  }
}
