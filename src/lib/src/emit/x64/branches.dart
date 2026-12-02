import 'dart:typed_data';

import '../machine.dart';

/// A branch destination in the layout with two-byte jumps.
final class Label() implements CodeLabel {
  int? _offset;

  void bind(int offset) {
    if (_offset != null) throw StateError('The label is already bound.');
    _offset = offset;
  }
}

final class _Branch(final int start, final int opcode, final Label label) {
  int get target => label._offset!;
  bool get isCall => opcode == 0xe8;
  int get growth => opcode == 0xeb ? 3 : 4;
  int distance = 0;
  bool get fits => distance >= -128 && distance <= 127;
}

/// Local jumps start short. Widening one can only increase the span of a
/// jump across it. Each jump widens at most once.
final class X64Branches() {
  final _branches = <_Branch>[];
  final _wide = <int>[], _growth = <int>[0];
  late Uint32List _pages;

  void add(int start, int opcode, Label label) {
    _branches.add(_Branch(start, opcode, label));
  }

  void _chooseWidths() {
    final pending = <int>[];
    void adjust(int index, int change) {
      final branch = _branches[index];
      if (branch.isCall || !branch.fits) return;
      branch.distance += change;
      if (!branch.fits) pending.add(index);
    }

    for (var i = 0; i < _branches.length; i++) {
      final branch = _branches[i];
      branch.distance = 0;
      adjust(i, branch.target - (branch.start + 2));
    }
    while (pending.isNotEmpty) {
      final i = pending.removeLast(), wide = _branches[i];
      // A jump still in range can cross this instruction only if its
      // start is within 128 bytes, even in the original shortest layout.
      for (var j = i - 1; j >= 0; j--) {
        final other = _branches[j];
        if (wide.start - other.start > 128) break;
        if (other.target > wide.start) adjust(j, wide.growth);
      }
      for (var j = i + 1; j < _branches.length; j++) {
        final other = _branches[j];
        if (other.start - wide.start > 126) break;
        if (other.target <= wide.start) adjust(j, -wide.growth);
      }
    }
  }

  /// Indexes the first widened instruction on or after each 256-byte page.
  void _index(int length) {
    _wide.clear();
    _growth.length = 1;
    _pages = Uint32List((length >> 8) + 1);
    var page = 0;
    for (final branch in _branches) {
      if (branch.fits) continue;
      while (page <= branch.start >> 8) {
        _pages[page++] = _wide.length;
      }
      _wide.add(branch.start);
      _growth.add(_growth.last + branch.growth);
    }
    while (page < _pages.length) {
      _pages[page++] = _wide.length;
    }
  }

  /// Maps an original instruction boundary or relocation field to final code.
  int offset(int pc) {
    var i = _pages[pc >> 8];
    while (i < _wide.length && _wide[i] < pc) {
      i++;
    }
    return pc + _growth[i];
  }

  Uint8List finish(List<int> bytes) {
    _chooseWidths();
    _index(bytes.length);
    final code = Uint8List(bytes.length + _growth.last);
    var from = 0, to = 0;
    for (final branch in _branches) {
      final start = branch.start;
      while (from < start) {
        code[to++] = bytes[from++];
      }
      from += branch.isCall ? 5 : 2;
      if (branch.isCall || branch.fits) {
        code[to++] = branch.opcode;
      } else if (branch.opcode == 0xeb) {
        code[to++] = 0xe9;
      } else {
        code[to++] = 0x0f;
        code[to++] = branch.opcode + 0x10;
      }
      final width = branch.isCall || !branch.fits ? 4 : 1;
      final distance = offset(branch.target) - (to + width);
      for (var i = 0; i < width; i++) {
        code[to++] = distance >> (i * 8) & 0xff;
      }
    }
    code.setRange(to, code.length, bytes, from);
    return code;
  }
}
