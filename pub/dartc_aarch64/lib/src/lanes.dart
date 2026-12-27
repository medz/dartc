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

  /// LDR or STR of a Q at [base] plus [index], which counts vectors where
  /// [scaled] and otherwise bytes.
  void _lanesAtIndex(
    ValueId id,
    WordOp op,
    int base,
    int index, {
    bool scaled = false,
  }) {
    final at = index << 16 | (scaled ? 1 << 12 : 0) | base << 5;
    if (op is StoreLanes) {
      _words.add(0x3ca06800 | at | _readLanes(op.value, _doubleScratch));
      return;
    }
    final place = _allocation.locations[id]!;
    final d = (place.isRegister ? place.register : _doubleScratch) - d0;
    _words.add(0x3ce06800 | at | d);
    _keepLanes(place, d);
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

  void _takeLane(ValueId id, ValueId lanes, int index) {
    final d = _target(id), n = _readLanes(lanes, _doubleScratch);
    if (d < d0) {
      _words.add(0x4e083c00 | index << 20 | n << 5 | d); // UMOV
    } else {
      _words.add(0x5e080400 | index << 20 | n << 5 | d - d0); // DUP
    }
    _write(id, d);
  }

  /// Leaves the signs alone in their lanes, and then puts them side by side.
  void _takeSigns(ValueId id, LaneSigns op) {
    final d = _target(id), n = _readLanes(op.value, d0 + 30);
    final isWord = op.width == .word;
    _words.add((isWord ? 0x6f410400 : 0x6f210400) | n << 5 | 30); // USHR
    if (!isWord) _words.add(0x6f6117de); // USRA of words, by 31
    _words
      ..add(0x1e2603c0 | d) // FMOV
      ..add((isWord ? 0x4e183fc0 : 0x0e143fc0) | _right) // UMOV
      ..add(0x2a000000 | _right << 16 | (isWord ? 1 : 2) << 10 | d << 5 | d);
    _write(id, d);
  }

  /// A right shift is a left one by a negative count.
  void _shiftLanes(ShiftLanes op, int d) {
    final n = _readLanes(op.value, _doubleScratch);
    if (_allocation.constants[op.count] case final by? when by > 0) {
      final bits = 8 * op.width.bytes;
      _words.add(switch (op.shift) {
        .left => 0x4f005400 | bits + by << 16 | n << 5 | d, // SHL
        .right => 0x6f000400 | 2 * bits - by << 16 | n << 5 | d, // USHR
        .rightSigned => 0x4f000400 | 2 * bits - by << 16 | n << 5 | d, // SSHR
      });
      return;
    }
    var count = _read(op.count, _left);
    if (op.shift != .left) {
      _words.add(0xcb0003e0 | count << 16 | _left); // NEG
      count = _left;
    }
    final shift = op.shift == .right ? 0x6ea04400 : 0x4ea04400; // USHL, SSHL
    _words
      ..add(0x4e040c00 | count << 5 | 30) // DUP
      ..add(shift | 30 << 16 | n << 5 | d);
  }

  /// One instruction for the orders that have one, or else lane by lane.
  void _shuffleLanes(ShuffleLanes op, int d) {
    final isOne = op.left == op.right;
    final wanted = [
      for (var i = 0; i < 4; i++)
        (op.order >> 2 * i & 3) + (i < 2 || isOne ? 0 : 4),
    ];
    final numbers = isOne ? 3 : 7;
    for (final MapEntry(key: opcode, value: order) in _orders.entries) {
      if (sameValues([for (final at in order) at & numbers], wanted)) {
        final n = _readLanes(op.left, _doubleScratch);
        final m = isOne ? n : _readLanes(op.right, d0 + 30);
        return _words.add(opcode | m << 16 | n << 5 | d);
      }
    }
    // Another value can be in any register but V30 and V31, and the last of
    // these is that of a result on the stack. So V30 takes one operand after the
    // other, if they are there too.
    void keep(int spare) =>
        _words.add(0x4ea01c00 | d << 16 | d << 5 | spare); // MOV
    void put(int i, int n) {
      final at = (wanted[i] & 3) << 13;
      // DUP sets all lanes, and INS the others.
      if (i == 0) _words.add(0x4e040400 | at << 6 | n << 5 | d);
      if (wanted[i] == wanted[0]) return;
      _words.add(0x6e040400 | i << 19 | at | n << 5 | d);
    }

    var n = _readLanes(op.left, d0 + 30);
    final right = _allocation.locations[op.right]!;
    final isOver = right.isRegister && right.register == d0 + d;
    if (n == d) {
      keep(n = 30);
    } else if (isOver) {
      keep(31);
    }
    put(0, n);
    put(1, n);
    if (!isOne) n = isOver ? 31 : _readLanes(op.right, d0 + 30);
    put(2, n);
    put(3, n);
  }

  /// AESE adds the key to what it changes, so either one can be in its place.
  void _cipherRound(BinaryLanes op, int d) {
    var n = _readLanes(op.left, _doubleScratch);
    var m = _readLanes(op.right, d0 + 30);
    if (m == d) (n, m) = (m, n);
    if (n != d) _words.add(0x4ea01c00 | n << 16 | n << 5 | d); // MOV
    _words.add(0x4e284800 | m << 5 | d); // AESE
    if (op.operation == .aesKeyedRound) {
      _words.add(0x4e286800 | d << 5 | d); // AESMC
    }
  }

  void _makeLanes(ValueId id, WordOp op) {
    final at = _allocation.locations[id]!;
    final d = (at.isRegister ? at.register : _doubleScratch) - d0;
    switch (op) {
      case LoadLanes(:final address, :final offset):
        _transferLanes(d, _read(address, _left), offset, load: true);
      case RepeatLane(:final value) when _allocation.constants[value] == 0:
        _words.add(0x6f00e400 | d); // MOVI
      case RepeatLane(:final value, :final width, floating: true):
        final n = _read(value, _doubleScratch) - d0;
        // DUP from a lane
        _words.add(0x4e000400 | width.bytes << 16 | n << 5 | d);
      case RepeatLane(:final value, :final width):
        final n = _read(value, _left);
        _words.add(0x4e000c00 | width.bytes << 16 | n << 5 | d); // DUP
      case BinaryLanes(operation: .aesKeyedRound || .aesKeyedLastRound):
        _cipherRound(op, d);
      case BinaryLanes(:final operation, :final width, :final left):
        final l = _readLanes(left, _doubleScratch);
        final r = _readLanes(op.right, d0 + 30);
        // Of floating lanes there is only what is greater.
        final (n, m) = switch (operation) {
          .lessFloating || .lessOrEqualFloating => (r, l),
          _ => (l, r),
        };
        _words.add(_laneOpcode(operation, width) | m << 16 | n << 5 | d);
      case SelectLanes():
        _chooseLanes(op, d);
      case JoinWords(:final left, :final right):
        final n = _read(left, _doubleScratch) - d0;
        final m = _read(right, d0 + 30) - d0;
        _words.add(0x4ec03800 | m << 16 | n << 5 | d); // ZIP1
      case RootLanes(:final value, :final width):
        final n = _readLanes(value, _doubleScratch);
        _words.add(0x6ea1f800 | _twoLanes(width) | n << 5 | d); // FSQRT
      case WidenLanes(:final value, :final upper):
        final n = _readLanes(value, _doubleScratch);
        _words.add((upper ? 0x4e617800 : 0x0e617800) | n << 5 | d); // FCVTL
      case NarrowLanes(:final value):
        final n = _readLanes(value, _doubleScratch);
        _words.add(0x0e616800 | n << 5 | d); // FCVTN
      case ShiftLanes():
        _shiftLanes(op, d);
      case ShuffleLanes():
        _shuffleLanes(op, d);
      case HighLanes(:final value, :final first):
        final n = _readLanes(value, _doubleScratch);
        _words.add(0x6e000000 | n << 16 | first << 11 | n << 5 | d); // EXT
      case SwapLanes(:final value, :final width):
        final n = _readLanes(value, _doubleScratch);
        _words.add(_reverseLanes(width) | n << 5 | d);
      case SumHalves(:final value, :final width):
        var n = _readLanes(value, _doubleScratch);
        for (var size = width.index; size < 3; size++, n = d) {
          _words.add(0x6e202800 | size << 22 | n << 5 | d); // UADDLP
        }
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
      .multiply => 0x4e209c00 | width.index << 22,
      .and => 0x4e201c00,
      .or => 0x4ea01c00,
      .xor => 0x6e201c00,
      .addFloating => 0x4e20d400 | _twoLanes(width),
      .subtractFloating => 0x4ea0d400 | _twoLanes(width),
      .multiplyFloating => 0x6e20dc00 | _twoLanes(width),
      .divideFloating => 0x6e20fc00 | _twoLanes(width),
      .equal => 0x6e208c00 | width.index << 22,
      .greater => 0x4e203400 | width.index << 22,
      .greaterUnsigned => 0x6e203400 | width.index << 22,
      .equalFloating => 0x4e20e400 | _twoLanes(width),
      .lessFloating => 0x6ea0e400 | _twoLanes(width),
      .lessOrEqualFloating => 0x6e20e400 | _twoLanes(width),
      .polynomialLow => 0x0ee0e000, // PMULL
      .polynomialHigh => 0x4ee0e000, // PMULL2
      .takeBytes => 0x4e000000, // TBL
      .aesRound ||
      .aesLastRound ||
      .aesKeyedRound ||
      .aesKeyedLastRound => throw StateError('No single instruction'),
    };

/// The bit for two floating lanes in place of four.
int _twoLanes(AccessWidth width) => width == .word ? 1 << 22 : 0;

/// The instructions on two registers that take lanes in one order, where those
/// of the second register count from four.
const _orders = {
  0x4e803800: [0, 4, 1, 5], // ZIP1
  0x4e807800: [2, 6, 3, 7], // ZIP2
  0x4e801800: [0, 2, 4, 6], // UZP1
  0x4e805800: [1, 3, 5, 7], // UZP2
  0x4e802800: [0, 4, 2, 6], // TRN1
  0x4e806800: [1, 5, 3, 7], // TRN2
  0x4ec03800: [0, 1, 4, 5], // ZIP1 of halves
  0x4ec07800: [2, 3, 6, 7], // ZIP2 of halves
  0x6e002000: [1, 2, 3, 4], // EXT
  0x6e004000: [2, 3, 4, 5],
  0x6e006000: [3, 4, 5, 6],
};
