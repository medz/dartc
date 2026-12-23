part of 'emitter.dart';

/// Sixteen bytes at a time.
extension on FunctionEmitter {
  /// The register that has the lanes [value].
  int _readLanes(ValueId value, int scratch) {
    final at = _allocation.locations[value]!;
    if (at.isRegister) return at.register - d0;
    _transferLanes(scratch - d0, sp, 8 * _slot(at.slot!), load: true);
    return scratch - d0;
  }

  void _moveLanes(Location from, Location to) {
    int lanes(Location at) => switch (at.register) {
      left => _doubleScratch - d0,
      right => 30,
      final r => r - d0,
    };
    if (from.isRegister && to.isRegister) {
      final v = lanes(from);
      _words.add(0x4ea01c00 | v << 16 | v << 5 | lanes(to)); // MOV
    } else if (from.isRegister) {
      _transferLanes(lanes(from), sp, 8 * _slot(to.slot!), load: false);
    } else {
      _transferLanes(lanes(to), sp, 8 * _slot(from.slot!), load: true);
    }
  }

  void _transferLanes(int v, int base, int offset, {required bool load}) {
    final direct = load ? 0x3dc00000 : 0x3d800000; // LDR and STR of a Q
    if (offset >= 0 && offset < 1 << 16 && offset & 15 == 0) {
      _words.add(direct | offset ~/ 16 << 10 | base << 5 | v);
    } else if (offset >= -256 && offset < 256) {
      final near = direct - (1 << 24); // LDUR and STUR
      _words.add(near | (offset & 511) << 12 | base << 5 | v);
    } else {
      _words
        ..addAll(materialize(8, offset))
        // ADD with an extended register can read SP.
        ..add(0x8b286000 | base << 5 | 8)
        ..add(direct | 8 << 5 | v);
    }
  }

  void _storeLanes(StoreLanes op) {
    final v = _readLanes(op.value, _doubleScratch);
    _transferLanes(v, _read(op.address, _left), op.offset, load: false);
  }

  /// LDR or STR of a Q at the sum of two registers.
  void _lanesAtIndex(ValueId id, WordOp op, int base, int index) {
    final at = index << 16 | base << 5;
    if (op is StoreLanes) {
      _words.add(0x3ca06800 | at | _readLanes(op.value, _doubleScratch));
      return;
    }
    final place = _allocation.locations[id]!;
    final d = (place.isRegister ? place.register : _doubleScratch) - d0;
    _words.add(0x3ce06800 | at | d);
    _keepLanes(place, d);
  }

  /// UADDLV into the low part of a register, and FMOV from there.
  void _sumLanes(ValueId id, SumLanes op) {
    final n = _readLanes(op.value, _doubleScratch), d = _target(id);
    final v = _doubleScratch - d0;
    _words
      ..add(0x6e303800 | op.width.index << 22 | n << 5 | v)
      ..add(0x9e660000 | v << 5 | d);
    _write(id, d);
  }

  /// BIT, BIF and BSL write over one of what they read. Lanes without a
  /// register leave only two for all three, so their bits are exchanged.
  void _chooseLanes(SelectLanes op, int d) {
    final places = op.inputs.map((v) => _allocation.locations[v]!);
    if (d == _doubleScratch - d0 || places.any((at) => !at.isRegister)) {
      const other = 30, made = 31;
      void exchange(int opcode, ValueId by) {
        final m = _readLanes(by, d0 + other);
        _words.add(opcode | m << 16 | made << 5 | made);
      }

      _moveLanes(_allocation.locations[op.ifTrue]!, .inRegister(d0 + made));
      exchange(_laneOpcode(.xor, .word), op.ifFalse);
      exchange(_laneOpcode(.and, .word), op.condition);
      final b = _readLanes(op.ifFalse, d0 + other);
      _words.add(_laneOpcode(.xor, .word) | b << 16 | made << 5 | d);
      return;
    }
    final [mask, yes, no] = [for (final at in places) at.register - d0];
    if (d == no) {
      _words.add(0x6ea01c00 | mask << 16 | yes << 5 | d); // BIT
    } else if (d == yes) {
      _words.add(0x6ee01c00 | mask << 16 | no << 5 | d); // BIF
    } else {
      if (d != mask) _words.add(0x4ea01c00 | mask << 16 | mask << 5 | d);
      _words.add(0x6e601c00 | no << 16 | yes << 5 | d); // BSL
    }
  }

  /// Stores lanes made in [d] if they have no register.
  void _keepLanes(Location at, int d) {
    if (at.isRegister) return;
    _transferLanes(d, sp, 8 * _slot(at.slot!), load: false);
  }

  void _wordOfLanes(ValueId id, WordOp op) => switch (op) {
    LaneWord(:final value, :final index) => _takeLane(id, value, index),
    _ => _sumLanes(id, op as SumLanes),
  };

  void _takeLane(ValueId id, ValueId lanes, int index) {
    final d = _target(id), n = _readLanes(lanes, _doubleScratch);
    _words.add(0x4e083c00 | index << 20 | n << 5 | d); // UMOV
    _write(id, d);
  }

  void _makeLanes(ValueId id, WordOp op) {
    final at = _allocation.locations[id]!;
    final d = (at.isRegister ? at.register : _doubleScratch) - d0;
    switch (op) {
      case LoadLanes(:final address, :final offset):
        _transferLanes(d, _read(address, _left), offset, load: true);
      case RepeatLane(:final value) when _allocation.constants[value] == 0:
        _words.add(0x6f00e400 | d); // MOVI
      case RepeatLane(:final value, floating: true):
        final n = _read(value, _doubleScratch) - d0;
        _words.add(0x4e080400 | n << 5 | d); // DUP from a lane
      case RepeatLane(:final value, :final width):
        final n = _read(value, _left);
        _words.add(0x4e000c00 | width.bytes << 16 | n << 5 | d); // DUP
      case BinaryLanes(:final operation, :final width, :final left):
        final l = _readLanes(left, _doubleScratch);
        final r = _readLanes(op.right, d0 + 30);
        // For doubles there is only what is greater.
        final (n, m) = switch (operation) {
          .lessDouble || .lessOrEqualDouble => (r, l),
          _ => (l, r),
        };
        _words.add(_laneOpcode(operation, width) | m << 16 | n << 5 | d);
      case SelectLanes():
        _chooseLanes(op, d);
      case HighLanes(:final value, :final first):
        final n = _readLanes(value, _doubleScratch);
        _words.add(0x6e000000 | n << 16 | first << 11 | n << 5 | d); // EXT
      case SwapLanes(:final value, :final width):
        final n = _readLanes(value, _doubleScratch);
        _words.add(_reverseLanes(width) | n << 5 | d);
      default:
        throw StateError('No operation on lanes: $op');
    }
    _keepLanes(at, d);
  }
}

/// REV16, REV32 or REV64 of single bytes.
int _reverseLanes(AccessWidth width) => switch (width) {
  .half => 0x4e201800,
  .word32 => 0x6e200800,
  .word => 0x4e200800,
  .byte => throw StateError('A byte has no order'),
};

int _laneOpcode(LaneArithmetic operation, AccessWidth width) =>
    switch (operation) {
      .add => 0x4e208400 | width.index << 22,
      .subtract => 0x6e208400 | width.index << 22,
      .and => 0x4e201c00,
      .or => 0x4ea01c00,
      .xor => 0x6e201c00,
      .addDouble => 0x4e60d400,
      .subtractDouble => 0x4ee0d400,
      .multiplyDouble => 0x6e60dc00,
      .divideDouble => 0x6e60fc00,
      .equal => 0x6e208c00 | width.index << 22,
      .greater => 0x4e203400 | width.index << 22,
      .greaterUnsigned => 0x6e203400 | width.index << 22,
      .lessDouble => 0x6ee0e400,
      .lessOrEqualDouble => 0x6e60e400,
    };
