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

  /// The constants that were there when the tables got their places, of which
  /// the small ones lie between these.
  final Map<String, Uint8List> parts = const {},
  int next = 0,
}) {
  final int _next = next;
  final Uint8List bytes = bytes.asUnmodifiableView();
  final Map<String, int> offsets = .unmodifiableOf(offsets);
  final Map<int, String> pointers = .unmodifiableOf(pointers);
  final List<SymbolDifference> differences = .unmodifiableOf(differences);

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
  /// distance from the table to a symbol. Other tables and small [data] lie in
  /// what is left between them, or tables begin at the same address.
  factory _constants(
    Map<String, Uint8List> data,
    Map<String, Map<int, String>> tables,
    int alignment,
    String? id,
    Map<String, int> alignments, {
    DataSection? prefix,
  }) {
    _checkAlignment(alignment);
    final offsets = <String, int>{...?prefix?.offsets};
    final differences = <SymbolDifference>[...?prefix?.differences];
    final parts = {...data, ?id: Uint8List(16)};
    var boundary = prefix?.alignment ?? alignment;
    var end = prefix?.bytes.length ?? 0, room = end;
    for (final part in parts.values) {
      room += part.length;
    }
    final joined = _joined(tables);
    final places = _Places();
    for (final table in joined) {
      table.base = places.take(table.indices, from: -(room ~/ 4));
    }
    final between = places.between(data, alignments, alignment);
    parts.forEach((name, part) {
      if (between.containsKey(name)) return;
      final required = max(alignment, alignments[name] ?? 1);
      boundary = max(boundary, required);
      offsets[name] = end = aligned(end, required);
      end += part.length;
    });
    for (final table in joined) {
      end = max(end, table.base * -4);
    }
    final origin = aligned(end, joined.isEmpty ? 4 : alignment);
    for (final name in between.keys) {
      offsets[name] = origin + between[name]!;
    }
    for (final _JoinedTable(:names, :targets, :indices, :base) in joined) {
      final start = origin + base * 4;
      for (final name in names) {
        offsets[name] = start;
      }
      for (final i in indices) {
        differences.add((
          offset: start + i * 4,
          base: names.first,
          target: targets[i]!,
        ));
      }
    }
    final bytes = Uint8List(origin + places.end * 4);
    if (prefix != null) bytes.setAll(0, prefix.bytes);
    parts.forEach((name, part) => bytes.setAll(offsets[name]!, part));
    return DataSection._(
      bytes,
      offsets,
      boundary,
      differences: differences,
      parts: prefix?.parts ?? data,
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

/// The functions of the tables with [names], which begin at one address.
final class _JoinedTable(
  final List<String> names,
  final Map<int, String> targets,
) {
  late final indices = targets.keys.toList()..sort();
  var base = 0;

  /// More targets rule out more starts. A wide span leaves fewer starts
  /// that do not extend the section. The tables with both come first.
  late final weight = indices.length * (indices.last - indices.first + 1);
}

/// The [tables], those as one that have the same functions wherever both have
/// one, if that is so at four indices or more. What has the fewest gaps left to
/// fit in comes first.
List<_JoinedTable> _joined(Map<String, Map<int, String>> tables) {
  final joined = <_JoinedTable>[], having = <(int, String), List<int>>{};
  final sorted = [
    for (final MapEntry(:key, :value) in tables.entries)
      _JoinedTable([key], value),
  ]..sort(_byWeight);
  for (final table in sorted) {
    final shared = <int, int>{};
    for (final MapEntry(key: i, value: target) in table.targets.entries) {
      for (final other in having[(i, target)] ?? const <int>[]) {
        shared[other] = (shared[other] ?? 0) + 1;
      }
    }
    var into = -1, most = 3;
    shared.forEach((other, count) {
      if (count > most && _agree(table.targets, joined[other].targets)) {
        (into, most) = (other, count);
      }
    });
    if (into < 0) {
      into = joined.length;
      joined.add(_JoinedTable([], {}));
    }
    final _JoinedTable(:names, :targets) = joined[into];
    names.addAll(table.names);
    table.targets.forEach((i, target) {
      if (targets.containsKey(i)) return;
      targets[i] = target;
      (having[(i, target)] ??= []).add(into);
    });
  }
  return joined..sort(_byWeight);
}

bool _agree(Map<int, String> a, Map<int, String> b) =>
    a.entries.every((e) => (b[e.key] ?? e.value) == e.value);

/// A sort may put equals in any order, so names tell those of one weight apart.
int _byWeight(_JoinedTable a, _JoinedTable b) {
  final order = b.weight.compareTo(a.weight);
  return order != 0 ? order : a.names.first.compareTo(b.names.first);
}

/// The places in a row that something takes, a bit for each.
final class _Places() {
  var _taken = Uint32List(2);

  /// No place before this one is free, and none is taken from [end] on.
  var _free = 0, end = 0;

  /// The first base at or after [from] at which all [offsets] fit. The base
  /// can precede the row, but its first occupied place cannot.
  int take(List<int> offsets, {required int from}) {
    while (_from(_free) & 1 != 0) {
      _free++;
    }
    var start = max(from, _free - offsets.first), taken = _all;
    for (; taken == _all; start += 32) {
      taken = 0;
      for (final i in offsets) {
        taken |= _from(start + i);
        if (taken == _all) break;
      }
    }
    // The first of the places at which all are free.
    start += (~taken & taken + 1).bitLength - 33;
    end = max(end, start + offsets.last + 1);
    if (end >> 5 >= _taken.length) {
      _taken = Uint32List((end >> 5) * 2)..setAll(0, _taken);
    }
    for (final i in offsets) {
      _taken[start + i >> 5] |= 1 << (start + i & 31);
    }
    return start;
  }

  /// Where the parts of [data] lie that fit in what is free before [end], in
  /// bytes. The longest that fits comes first.
  Map<String, int> between(
    Map<String, Uint8List> data,
    Map<String, int> alignments,
    int alignment,
  ) {
    final result = <String, int>{};
    if (end == 0) return result;
    final byLength = <int, List<String>>{};
    for (final MapEntry(key: name, value: part) in data.entries) {
      if ((alignments[name] ?? 1) <= alignment) {
        (byLength[part.length] ??= []).add(name);
      }
    }
    final lengths = byLength.keys.toList()..sort();
    for (var i = 0; i < end; i++) {
      var at = aligned(i * 4, alignment);
      while (i < end && _from(i) & 1 == 0) {
        i++;
      }
      for (final length in lengths.reversed) {
        final names = byLength[length]!;
        while (names.isNotEmpty && at + length <= i * 4) {
          result[names.removeLast()] = at;
          at = aligned(at + length, alignment);
        }
      }
    }
    return result;
  }

  static const _all = 0xffffffff;

  /// Which of the 32 places from [start] on are taken.
  int _from(int start) {
    final i = start >> 5;
    return (_word(i) | _word(i + 1) << 32) >>> (start & 31) & _all;
  }

  int _word(int i) => i < _taken.length ? _taken[i] : 0;
}
