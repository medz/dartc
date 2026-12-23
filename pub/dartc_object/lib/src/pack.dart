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

  /// Holds [data] and [tables]. The word at each place of a table has the
  /// distance from the table to a symbol. Other tables lie in what is left
  /// between them.
  factory _constants(
    Map<String, Uint8List> data,
    Map<String, Map<int, String>> tables,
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
    out.add(Uint8List(-out.length % 4));
    final words = <SymbolDifference?>[], origin = out.length;
    var free = 0;
    // What has the fewest gaps left to fit in goes first. A sort may put equals
    // in any order, so names tell those of one length apart.
    for (final MapEntry(key: base, value: targets)
        in tables.entries.toList()..sort((a, b) {
          final byLength = b.value.length.compareTo(a.value.length);
          return byLength != 0 ? byLength : a.key.compareTo(b.key);
        })) {
      while (free < words.length && words[free] != null) {
        free++;
      }
      final required = alignments[base] ?? 1;
      boundary = max(boundary, required);
      var at = max(0, free - targets.keys.first);
      while ((origin + at * 4) % required != 0 ||
          targets.keys.any((i) => words.elementAtOrNull(at + i) != null)) {
        at++;
      }
      offsets[base] = origin + at * 4;
      targets.forEach((i, target) {
        while (words.length <= at + i) {
          words.add(null);
        }
        final offset = origin + (at + i) * 4;
        words[at + i] = (offset: offset, base: base, target: target);
      });
    }
    differences.addAll(words.nonNulls);
    out.add(Uint8List(words.length * 4));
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
