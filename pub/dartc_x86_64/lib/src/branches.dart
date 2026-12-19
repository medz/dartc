part of '../dartc_x86_64.dart';

final class _Branch(final int start, final int opcode, final CodeLabel label) {
  bool get call => opcode == 0xe8;
  int get growth => opcode == 0xeb ? 3 : 4;
  int get end => start + (call ? 5 : 2);
}

/// Only widened jumps change the layout. Calls always take five bytes.
final class _Layout(List<_Branch> branches) {
  final _changes = <(int, int)>[];
  int get growth => _changes.isEmpty ? 0 : _changes.last.$2;

  this {
    final distances = List<int>.filled(branches.length, 0);
    final pending = <int>[];
    void move(int i, int delta) {
      if (branches[i].call || distances[i].bitLength >= 8) return;
      distances[i] += delta;
      if (distances[i].bitLength >= 8) pending.add(i);
    }

    for (final (i, b) in branches.indexed) {
      move(i, b.label.offset - b.end);
    }
    // Widening a jump can only increase the span of a jump that crosses
    // it. Each widens once, and only nearby short jumps can still cross it.
    while (pending.isNotEmpty) {
      final i = pending.removeLast(), jump = branches[i];
      for (var j = i - 1; j >= 0; j--) {
        final b = branches[j];
        if (jump.start - b.end > 127) break;
        if (b.label.offset > jump.start) move(j, jump.growth);
      }
      for (var j = i + 1; j < branches.length; j++) {
        final b = branches[j];
        if (b.start - jump.start > 126) break;
        if (b.label.offset <= jump.start) move(j, -jump.growth);
      }
    }
    for (final (i, b) in branches.indexed) {
      if (distances[i].bitLength >= 8) {
        _changes.add((b.start, growth + b.growth));
      }
    }
  }

  /// A jump's own growth first counts at the instruction after it.
  int offset(int pc) {
    var low = 0, high = _changes.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (_changes[mid].$1 < pc) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low == 0 ? pc : pc + _changes[low - 1].$2;
  }

  Uint8List encode(CodePages bytes, List<_Branch> branches) {
    final result = Uint8List(bytes.length + growth);
    final data = ByteData.sublistView(result);
    var from = 0, to = 0, change = 0;
    for (final b in branches) {
      final start = to + b.start - from;
      bytes.copy(result, to, start, from);
      from = b.end;
      to = start;
      final wide = change < _changes.length && _changes[change].$1 == b.start;
      if (wide) {
        change++;
        if (b.opcode == 0xeb) {
          result[to++] = 0xe9;
        } else {
          result[to++] = 0x0f;
          result[to++] = b.opcode + 0x10;
        }
      } else {
        result[to++] = b.opcode;
      }
      final width = wide || b.call ? 4 : 1;
      final distance = offset(b.label.offset) - (to + width);
      if (distance.bitLength >= width * 8) throw RangeError.value(distance);
      if (width == 1) {
        data.setInt8(to, distance);
      } else {
        data.setInt32(to, distance, .little);
      }
      to += width;
    }
    bytes.copy(result, to, result.length, from);
    return result;
  }
}

extension on _Emitter {
  /// The branch edges into blocks that nothing else enters, including the
  /// call, which enters the first block.
  Map<BlockId, Edge> _branchEntries() {
    final entries = <BlockId, Edge?>{function.blocks.first.id: null};
    for (final block in function.blocks) {
      final end = block.end;
      for (final edge in end.edges) {
        entries[edge.block] =
            entries.containsKey(edge.block) ||
                end is! Branch ||
                end.yes.block == end.no.block
            ? null
            : edge;
      }
    }
    return {for (final MapEntry(:key, :value) in entries.entries) key: ?value};
  }

  /// The moves of such an edge run where its block starts, so the branch
  /// needs none and its other edge can fall through.
  List<Move> _arrivals(BlockId block) => switch (_entries[block]) {
    final edge? => alloc.edgeMoves(edge),
    null => const [],
  };

  List<Move> _departures(Edge edge) =>
      _entries.containsKey(edge.block) ? const [] : alloc.edgeMoves(edge);
}
