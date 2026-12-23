part of '../dartc_x86_64.dart';

/// Sixteen bytes at a time, with the SSE2 that every processor has.
extension on _Emitter {
  /// The register that has the lanes [value].
  int _readLanes(ValueId value, int scratch) {
    final at = alloc.locations[value]!;
    if (at.isRegister) return at.register - _xmm;
    a.loadVector(scratch - _xmm, _twoSlots(at));
    return scratch - _xmm;
  }

  /// Slots grow down, so the second one has the lower address.
  Memory _twoSlots(Location at) => _place(_savedWords + at.slot! + 1);

  void _moveLanes(Location from, Location to) {
    int lanes(Location at) => switch (at.register) {
      moves.left => _floatTemp,
      moves.right => _floatRight,
      final r => r,
    };
    if (from.isRegister && to.isRegister) {
      _copy(lanes(to), lanes(from));
    } else if (from.isRegister) {
      a.storeVector(lanes(from) - _xmm, _twoSlots(to));
    } else {
      a.loadVector(lanes(to) - _xmm, _twoSlots(from));
    }
  }

  /// Loads or stores lanes at [place].
  void _lanesAt(ValueId id, WordOp op, Memory place) {
    if (op is StoreLanes) {
      a.storeVector(_readLanes(op.value, _floatTemp), place);
      return;
    }
    final at = alloc.locations[id]!;
    final d = (at.isRegister ? at.register : _floatTemp) - _xmm;
    a.loadVector(d, place);
    if (!at.isRegister) a.storeVector(d, _twoSlots(at));
  }

  void _makeLanes(ValueId id, WordOp op) {
    final at = alloc.locations[id]!;
    final d = (at.isRegister ? at.register : _floatTemp) - _xmm;
    switch (op) {
      case RepeatLane():
        _repeat(d, op);
      case BinaryLanes(:final operation, :final width, :final left):
        // SSE2 overwrites its first operand.
        var r = _readLanes(op.right, _floatRight);
        final l = _readLanes(left, _floatTemp);
        if (r == d && l != d) {
          a.sse(.movapd, _floatRight - _xmm, r);
          r = _floatRight - _xmm;
        }
        if (l != d) a.sse(.movapd, d, l);
        a.sse(_laneOpcode(operation, width), d, r);
      default:
        throw StateError('No operation on lanes: $op');
    }
    if (!at.isRegister) a.storeVector(d, _twoSlots(at));
  }

  void _wordOfLanes(int d, WordOp op) => switch (op) {
    LaneWord(:final value, :final index) => _takeLane(d, value, index),
    _ => _sumLanes(d, op as SumLanes),
  };

  void _takeLane(int d, ValueId value, int index) {
    var lanes = _readLanes(value, _floatTemp);
    if (index == 1) {
      a
        ..sse(.pshufd, _floatTemp - _xmm, lanes)
        .._byte(0xee);
      lanes = _floatTemp - _xmm;
    }
    a.floatToBits(d, lanes);
  }

  /// Adds neighbours until two words are left, and then those.
  void _sumLanes(int d, SumLanes op) {
    final all = _floatTemp - _xmm, other = _floatRight - _xmm;
    final from = _readLanes(op.value, _floatTemp);
    if (from != all) a.sse(.movapd, all, from);
    void pairs(int bytes, Sse add) {
      final bits = 4 * bytes;
      a
        ..sse(.movapd, other, all)
        ..shiftVector(other, bits, bytes: bytes)
        ..shiftVector(all, bits, bytes: bytes, left: true)
        ..shiftVector(all, bits, bytes: bytes)
        ..sse(add, all, other);
    }

    if (op.width == .byte) {
      a
        ..sse(.pxor, other, other)
        ..sse(.psadbw, all, other);
    }
    if (op.width == .half) pairs(4, .paddd);
    if (op.width != .byte) pairs(8, .paddq);
    a
      ..sse(.pshufd, other, all)
      .._byte(0xee)
      ..sse(.paddq, all, other)
      ..floatToBits(d, all);
  }

  void _repeat(int d, RepeatLane op) {
    if (alloc.constants[op.value] == 0) return a.sse(.pxor, d, d);
    _into(d + _xmm, op.value);
    if (op.width == .byte) a.sse(.punpcklbw, d, d);
    if (op.width.bytes <= 2) a.sse(.punpcklwd, d, d);
    if (op.width == .word) {
      a.sse(.punpcklqdq, d, d);
    } else {
      a
        ..sse(.pshufd, d, d)
        .._byte(0);
    }
  }
}

Sse _laneOpcode(LaneArithmetic operation, AccessWidth width) =>
    switch (operation) {
      .add => switch (width) {
        .byte => .paddb,
        .half => .paddw,
        .word32 => .paddd,
        .word => .paddq,
      },
      .subtract => switch (width) {
        .byte => .psubb,
        .half => .psubw,
        .word32 => .psubd,
        .word => .psubq,
      },
      .and => .pand,
      .or => .por,
      .xor => .pxor,
      .addDouble => .addpd,
      .subtractDouble => .subpd,
      .multiplyDouble => .mulpd,
      .divideDouble => .divpd,
    };
