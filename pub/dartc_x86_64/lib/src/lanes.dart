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
        final l = _readLanes(left, _floatTemp);
        final r = _readLanes(op.right, _floatRight);
        if (operation == .multiply && width == .word32) {
          _multiplyLanes(at, d, l, r);
          break;
        }
        if (operation == .aesRound || operation == .aesLastRound) {
          a.sse(.pxor, d, _over(d, l, r));
          const z = 14;
          a
            ..sse(.pxor, z, z)
            ..sse(_laneOpcode(operation, width), d, z);
          break;
        }
        a.sse(_laneOpcode(operation, width), d, _over(d, l, r));
      case ShuffleLanes(:final left, :final right, :final order):
        final l = _readLanes(left, _floatTemp);
        final r = _readLanes(right, _floatRight);
        a
          ..sse(.shufps, d, _over(d, l, r))
          .._byte(order);
      case JoinWords(:final left, :final right):
        final l = _read(left, _floatTemp) - _xmm;
        final r = _read(right, _floatRight) - _xmm;
        a.sse(.punpcklqdq, d, _over(d, l, r));
      case RootLanes(:final value, :final width):
        final from = _readLanes(value, _floatTemp);
        a.sse(width == .word ? .sqrtpd : .sqrtps, d, from);
      case NarrowLanes(:final value):
        a.sse(.cvtpd2ps, d, _readLanes(value, _floatTemp));
      case WidenLanes(:final value, :final upper):
        var from = _readLanes(value, _floatTemp);
        if (upper) {
          a
            ..sse(.pshufd, d, from)
            .._byte(0xee);
          from = d;
        }
        a.sse(.cvtps2pd, d, from);
      case ShiftLanes():
        _shiftLanes(d, op);
      case SelectLanes():
        _chooseLanes(d, op);
      case SumHalves():
        _sumHalves(d, op);
      case HighLanes(:final value, :final first):
        final from = _readLanes(value, _floatTemp);
        if (from != d) a.sse(.movaps, d, from);
        a.dropBytes(d, first);
      case SwapLanes(:final value, :final width):
        final from = _readLanes(value, _floatTemp);
        if (from != d) a.sse(.movaps, d, from);
        _swapLanes(d, width);
      default:
        throw StateError('No operation on lanes: $op');
    }
    if (!at.isRegister) a.storeVector(d, _twoSlots(at));
  }

  /// SSE2 overwrites its first operand. Copies [l] to [d] for that, and gives
  /// the place of [r] after it.
  int _over(int d, int l, int r) {
    if (l == d) return r;
    if (r == d) a.sse(.movaps, r = _floatRight - _xmm, d);
    a.sse(.movaps, d, l);
    return r;
  }

  /// SSE2 multiplies only the lower lane of each pair, and gives both halves of
  /// the product.
  void _multiplyLanes(Location at, int d, int l, int r) {
    final left = _floatTemp - _xmm, right = _floatRight - _xmm;
    if (l != left) a.sse(.movaps, left, l);
    if (r != right) a.sse(.movaps, right, r);
    // Without a register for the result, another one waits in its slot.
    final low = d == left ? 0 : d;
    if (low != d) a.storeVector(low, _twoSlots(at));
    a
      ..sse(.movaps, low, left)
      ..sse(.pmuludq, low, right)
      ..shiftVector(left, .right, 32, bytes: 8)
      ..shiftVector(right, .right, 32, bytes: 8)
      ..sse(.pmuludq, left, right)
      ..sse(.pshufd, low, low)
      .._byte(8)
      ..sse(.pshufd, left, left)
      .._byte(8)
      ..sse(.punpckldq, low, left);
    if (low == d) return;
    a
      ..sse(.movaps, d, low)
      ..loadVector(low, _twoSlots(at));
  }

  void _shiftLanes(int d, ShiftLanes op) {
    final count = alloc.constants[op.count];
    if (count == null) {
      a.bitsToFloat(_floatRight - _xmm, _read(op.count, _tmp));
    }
    final from = _readLanes(op.value, _floatTemp);
    if (from != d) a.sse(.movaps, d, from);
    if (count != null) {
      return a.shiftVector(d, op.shift, count, bytes: op.width.bytes);
    }
    final Sse shift = switch (op.shift) {
      .left => .pslld,
      .right => .psrld,
      .rightSigned => .psrad,
    };
    a.sse(shift, d, _floatRight - _xmm);
  }

  /// Swaps the bytes of each half and then the halves of each number.
  void _swapLanes(int d, AccessWidth width) {
    final other = _floatRight - _xmm;
    a
      ..sse(.movaps, other, d)
      ..shiftVector(other, .right, 8, bytes: 2)
      ..shiftVector(d, .left, 8, bytes: 2)
      ..sse(.por, d, other);
    if (width == .half) return;
    final order = width == .word ? 0x1b : 0xb1;
    a
      ..sse(.pshuflw, d, d)
      .._byte(order)
      ..sse(.pshufhw, d, d)
      .._byte(order);
  }

  /// Exchanges the bits in which the two differ where [SelectLanes.condition]
  /// has them.
  void _chooseLanes(int d, SelectLanes op) {
    int? place(ValueId v) => switch (alloc.locations[v]!) {
      final at when at.isRegister => at.register - _xmm,
      _ => null,
    };
    int read(ValueId v) => _readLanes(v, _floatRight);
    final no = place(op.ifFalse);
    final made = d == no || d == place(op.condition) ? _floatTemp - _xmm : d;
    final yes = _readLanes(op.ifTrue, made + _xmm);
    if (yes != made) a.sse(.movaps, made, yes);
    a
      ..sse(.pxor, made, read(op.ifFalse))
      ..sse(.pand, made, read(op.condition));
    if (d == no) {
      a.sse(.pxor, d, made);
    } else {
      a.sse(.pxor, made, read(op.ifFalse));
      if (d != made) a.sse(.movaps, d, made);
    }
  }

  void _takeLane(int d, ValueId value, int index) {
    final lanes = _readLanes(value, _floatTemp);
    if (index == 0) return _copy(d, lanes + _xmm);
    final to = d >= _xmm ? d : _floatTemp;
    a
      ..sse(.pshufd, to - _xmm, lanes)
      .._byte(0xee);
    _copy(d, to);
  }

  /// Adds neighbours until two words are left.
  void _sumHalves(int d, SumHalves op) {
    final other = _floatRight - _xmm;
    final from = _readLanes(op.value, _floatTemp);
    if (from != d) a.sse(.movaps, d, from);
    if (op.width == .byte) {
      a
        ..sse(.pxor, other, other)
        ..sse(.psadbw, d, other);
      return;
    }
    for (final (bytes, add) in [
      if (op.width == .half) (4, Sse.paddd),
      (8, Sse.paddq),
    ]) {
      final bits = 4 * bytes;
      a
        ..sse(.movaps, other, d)
        ..shiftVector(other, .right, bits, bytes: bytes)
        ..shiftVector(d, .left, bits, bytes: bytes)
        ..shiftVector(d, .right, bits, bytes: bytes)
        ..sse(add, d, other);
    }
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
      .multiply => switch (width) {
        .half => .pmullw,
        _ => throw StateError('SSE2 multiplies no other lanes'),
      },
      .and => .pand,
      .or => .por,
      .xor => .pxor,
      .addFloating => width == .word ? .addpd : .addps,
      .subtractFloating => width == .word ? .subpd : .subps,
      .multiplyFloating => width == .word ? .mulpd : .mulps,
      .divideFloating => width == .word ? .divpd : .divps,
      .equal => switch (width) {
        .byte => .pcmpeqb,
        .half => .pcmpeqw,
        .word32 => .pcmpeqd,
        .word => throw StateError('SSE2 compares no words'),
      },
      .greater => switch (width) {
        .byte => .pcmpgtb,
        .half => .pcmpgtw,
        .word32 => .pcmpgtd,
        .word => throw StateError('SSE2 compares no words'),
      },
      .greaterUnsigned => throw StateError('SSE2 knows only signed numbers'),
      .equalFloating => width == .word ? .cmpeqpd : .cmpeqps,
      .lessFloating => width == .word ? .cmpltpd : .cmpltps,
      .lessOrEqualFloating => width == .word ? .cmplepd : .cmpleps,
      .aesRound => .aesenc,
      .aesLastRound => .aesenclast,
      .polynomialLow => .pclmullqlqdq,
      .polynomialHigh => .pclmulhqhqdq,
      .takeBytes => .pshufb,
    };
