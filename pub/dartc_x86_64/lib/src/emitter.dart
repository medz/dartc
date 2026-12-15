part of '../dartc_x86_64.dart';

/// A constant power of two needs no implicit RDX:RAX dividend.
int? _shift(int? bits) => bits != null && bits > 0 && bits & (bits - 1) == 0
    ? bits.bitLength - 1
    : null;

RegisterFile _file(LirFunction function, bool isolated) {
  final numbers = <ValueId, int>{};
  for (final block in function.blocks) {
    for (final (id, op) in block.definitions) {
      if (op is ConstI64) numbers[id] = op.bits;
      if (op is UnsignedDivideI64 && _shift(numbers[op.right]) == null) {
        return isolated ? _localDivision : _division;
      }
    }
  }
  return isolated ? _local : _ordinary;
}

/// Compiles one LIR function using the System V AMD64 calling convention.
Fragment compileFunction(
  LirFunction function,
  String symbol,
  String Function(Declaration) symbolOf, {
  Map<String, int> isolated = const {},
}) => _Emitter(function, symbolOf, isolated).emit(symbol);

final class _Emitter(
  final LirFunction function,
  final String Function(Declaration) symbolOf,
  final Map<String, int> isolated,
) {
  final a = X64Assembler();
  late final alloc = RegisterAllocation(
    function,
    _file(function, isolated.isNotEmpty),
    isolated: isolated,
    isolate: 15,
    immediateCopies: true,
  );
  late final labels = {
    for (final block in function.blocks) block.id: CodeLabel(),
  };
  final points = <Safepoint>[];
  late final bytes =
      (8 * (alloc.saved.length + alloc.slots) + alloc.bufferBytes + 15) & -16;
  late final localBytes = bytes - 8 * alloc.saved.length;
  late final framed = alloc.calls || bytes != 0;

  Fragment emit(String symbol) {
    _enter();
    final blocks = alloc.layout();
    for (final (i, block) in blocks.indexed) {
      a.bind(labels[block.id]!);
      final ops = block.definitions;
      X64Condition? comparison;
      for (var j = 0; j < ops.length; j++) {
        var (id, op) = ops[j];
        if (alloc.indexedUpdate(ops, j) case final update?) {
          final at = Memory(
            update.base,
            index: update.index,
            shift: update.words ? 3 : 0,
          );
          a.binaryAt(update.set ? .or : .and, at, update.mask);
          j += 3;
          continue;
        }
        if (alloc.wordSeries(ops, j) case final run?) {
          _series(run);
          j += run.groups * 16 - 1;
          continue;
        }
        if (op is InitializeWord) {
          final end = _clear(ops, j, op);
          if (end != j) {
            j = end - 1;
            continue;
          }
        }
        final indexed = _address(ops, j);
        if (indexed != null) {
          (id, op) = ops[++j];
          if (op is StoreWord) {
            _storeAt(op.value, op.width, indexed);
            continue;
          }
        }
        if (op is! LoadWord) {
          _operation(id, op);
          continue;
        }
        if (alloc.uses(id) == 0) continue;
        final source =
            indexed ?? Memory(_read(op.address, _tmp), offset: op.offset);
        if (alloc.wordUpdate(ops, j) case final update? when indexed == null) {
          a.binaryAt(
            update.set ? .or : .and,
            source,
            _read(update.mask, _other),
          );
          j += 2;
          continue;
        }
        // A barrier's last read only decides its outgoing edge. Compare
        // the byte at the source without copying it into a register.
        if (block.end case Branch(:final condition)
            when op.width == .byte &&
                j + 1 == ops.length &&
                condition == id &&
                alloc.uses(id) == 1) {
          a._compareByteToZero(source);
          comparison = .notEqual;
          break;
        }
        if (op.width == .word &&
            j + 1 < ops.length &&
            _multiplyAt(id, source, ops[j + 1])) {
          j++;
          continue;
        }
        final at = alloc.locations[id]!;
        final dst = at.isRegister ? at.register : _tmp;
        a.loadWidth(_width(op.width), dst, source);
        if (!at.isRegister) _store(_tmp, at.slot);
      }
      _transfer(block.end, blocks.elementAtOrNull(i + 1)?.id, comparison);
    }
    final assembly = a.finish();
    return Fragment.assembled(symbol, assembly.text, [
      for (final p in points)
        p.at(assembly.finalOffset?.call(p.offset) ?? p.offset),
    ]);
  }

  Memory _place(int index) => Memory(_fp, offset: -8 * (index + 1));
  Memory _slot(int index) => _place(alloc.saved.length + index);

  void _enter() {
    if (framed) {
      a
        ..push(_fp)
        ..mov(_fp, _sp);
      for (final r in alloc.saved) {
        a.push(r);
      }
      // Each push touches its slot. Probe every further page, in order.
      for (var left = localBytes; left > 0; left -= 4096) {
        a.binaryImmediate(.sub, _sp, left > 4096 ? 4096 : left);
        if (bytes > 4096) a.store(_ax, const Memory(_sp));
      }
    }
    _moveAll([
      for (final (value, r) in _arguments(
        function.parameters,
        function.signature,
      ))
        if (alloc.locations[value] case final to?)
          (from: .inRegister(r), bits: null, to: to),
    ]);
  }

  void _leave() {
    if (!framed) return;
    final saved = alloc.saved;
    // A single load and leave are shorter than resetting SP to pop
    // one word. Two or more pops recover the cost of the adjustment.
    if (saved.length < 2) {
      if (saved.isNotEmpty) a.load(saved.single, _place(0));
      a.leave();
      return;
    }
    if (localBytes != 0) a.lea(_sp, _place(saved.length - 1));
    for (final r in saved.reversed) {
      a.pop(r);
    }
    a.pop(_fp);
  }

  // The two temporary locations of the parallel assignment use R10 and R11.
  int _register(Location at) => switch (at.register) {
    moves.left => _tmp,
    moves.right => _other,
    final r => r,
  };

  void _copy(int d, int s) {
    if (d == s) return;
    if (d >= _xmm) {
      if (s >= _xmm) {
        a.sse(.movapd, d - _xmm, s - _xmm);
      } else {
        a.bitsToFloat(d - _xmm, s);
      }
    } else if (s >= _xmm) {
      a.floatToBits(d, s - _xmm);
    } else {
      a.mov(d, s);
    }
  }

  void _store(int r, int slot) =>
      a.store(r >= _xmm ? r - _xmm : r, _slot(slot), float: r >= _xmm);

  void _load(int r, int slot) =>
      a.load(r >= _xmm ? r - _xmm : r, _slot(slot), float: r >= _xmm);

  void _constant(int d, int bits) {
    final word = d < _xmm ? d : _tmp;
    a.constant(word, bits);
    _copy(d, word);
  }

  void _moveAll(List<Move> plan) {
    for (final move in sequenceMoves(plan)) {
      _move(move);
    }
  }

  // On a transfer the preceding condition has already been consumed.
  // Select operands still use MOV to preserve flags for CMOV.
  void _move(Move move) {
    final (:from, :bits, :to) = move;
    if (!to.isRegister) {
      _store(_register(from!), to.slot);
      return;
    }
    final d = _register(to);
    if (from == null && bits == 0 && d < _xmm) {
      a._reg(0x31, d, d, wide: false);
    } else if (from == null) {
      _constant(d, bits!);
    } else if (from.isRegister) {
      _copy(d, _register(from));
    } else {
      _load(d, from.slot);
    }
  }

  int _read(ValueId value, int scratch) {
    if (alloc.constants[value] case final bits?) {
      _constant(scratch, bits);
    } else {
      final at = alloc.locations[value]!;
      if (at.isRegister) {
        if ((at.register < _xmm) == (scratch < _xmm)) return at.register;
        _copy(scratch, at.register);
      } else {
        _load(scratch, at.slot);
      }
    }
    return scratch;
  }

  void _into(int d, ValueId value) => _copy(d, _read(value, d));

  void _write(ValueId id, int r) {
    final at = alloc.locations[id];
    if (at == null) return;
    if (at.isRegister) {
      _copy(at.register, r);
    } else {
      _store(r, at.slot);
    }
  }

  /// Keep the previous instruction's inputs for the adjacent load. Only
  /// the load uses the address, so neither a move nor a spill separates them.
  Memory? _address(List<(ValueId, WordOp)> ops, int i) {
    if (i + 1 >= ops.length) return null;
    final (id, op) = ops[i];
    final next = ops[i + 1];
    if (op is SubProductI64) return _indexed(id, op, next);
    if (alloc.byteAddress(ops[i], next) case (final base, final index)) {
      return Memory(base, index: index);
    }
    return null;
  }

  Memory? _indexed(ValueId id, SubProductI64 op, (ValueId, WordOp) next) {
    if (next
        case (final out, LoadWord(:final address, width: .word, :final offset))
        when address == id && alloc.uses(id) == 1 && alloc.uses(out) != 0) {
      final factor = alloc.constants[op.right];
      final shift = _shift(factor?.abs());
      if (shift == null || shift > 3) return null;
      final place = alloc.locations[out]!;
      final d = place.isRegister ? place.register : _tmp;
      final base = _read(op.from, _tmp);
      var index = _read(op.left, _other);
      if (factor! > 0) {
        // NEG can overwrite the index only if the load also replaces it.
        if (index != d || base == d) {
          _copy(_other, index);
          index = _other;
        }
        a.neg(index);
      }
      return Memory(base, index: index, shift: shift, offset: offset);
    }
    return null;
  }

  /// IMUL reads the field once and overwrites the other factor in place.
  bool _multiplyAt(ValueId field, Memory source, (ValueId, WordOp) next) {
    if (next case (final out, MulI64(:final left, :final right))
        when (left == field || right == field) && alloc.uses(field) == 1) {
      final dst = alloc.locations[out];
      if (dst != null &&
          dst.isRegister &&
          dst == alloc.locations[left == field ? right : left]) {
        a.multiplyAt(dst.register, source);
        return true;
      }
    }
    return false;
  }

  void _storeAt(ValueId value, AccessWidth width, Memory at) {
    if (_immediate(value) case final bits?) {
      a._storeImmediate(width, bits, at);
    } else {
      a.storeWidth(_width(width), _read(value, _other), at, scratch: 0);
    }
  }

  void _operation(ValueId id, WordOp op) {
    switch (op) {
      case RetainReference():
        return;
      case StoreWord(:final address, :final value, :final width, :final offset):
        final at = Memory(_read(address, _tmp), offset: offset);
        _storeAt(value, width, at);
        return;
      case CallDirect(
        :final target,
        :final arguments,
        :final signature,
        :final variadic,
      ):
        _moveAll([
          for (final (value, r) in _arguments(arguments, signature))
            alloc.moveOf(value, .inRegister(r)),
        ]);
        if (variadic) a.constant(_ax, signature.doubles.length);
        if (alloc.tailCalls.contains(id)) {
          _leave();
          a.tailCall(symbolOf(target));
          return;
        }
        a.call(symbolOf(target));
        _called(id, _result(signature));
        return;
      case CallAddress(:final address, :final arguments):
        _moveAll([
          alloc.moveOf(address, const .inRegister(_ax)),
          for (final (i, value) in arguments.indexed)
            alloc.moveOf(value, .inRegister(_words[i])),
        ]);
        a.callRegister(_ax);
        _called(id, _ax);
        return;
      default:
        break;
    }
    if (alloc.uses(id) == 0 ||
        alloc.constants.containsKey(id) ||
        alloc.comparisons.containsKey(id)) {
      return;
    }
    final at = alloc.locations[id]!;
    final d = at.isRegister
        ? at.register
        : alloc.doubles.contains(id)
        ? _floatTemp
        : _tmp;
    _compute(d, id, op);
    if (!at.isRegister) _store(d, at.slot);
  }

  late final _saved = {
    for (final (i, reg) in alloc.saved.indexed)
      alloc.registers.preserved.indexOf(reg): -_place(i).offset,
  };

  void _called(ValueId id, int r) {
    if (alloc.safepoints[id] case (:final slots, :final registers)) {
      points.add(
        Safepoint(
          a.offset,
          [for (final slot in slots) -_slot(slot).offset],
          registers: registers,
          saved: _saved,
        ),
      );
    }
    _write(id, r);
  }

  Access _width(AccessWidth width) => switch (width) {
    .byte => .u8,
    .word32 => .u32,
    .word => .i64,
  };

  void _compute(int d, ValueId id, WordOp op) {
    switch (op) {
      case CopyI64(:final value):
        _into(d, value);
      case SignedI64ToF64(:final value):
        a.intToFloat(d - _xmm, _read(value, _tmp));
      case SqrtF64(:final value):
        a.sse(.sqrtsd, d - _xmm, _read(value, _floatTemp) - _xmm);
      case RotateRightI64(:final value, :final bits):
        _into(d, value);
        a.shiftImmediate(.ror, d, bits);
      case PopulationI64(:final value):
        _population(d, value);
      case CountZerosI64(:final value, :final trailing):
        a._countZeros(d, _read(value, _tmp), _other, trailing: trailing);
      case ZeroExtendI32(:final value) || SignExtendI32(:final value):
        a.extend32(d, _read(value, _tmp), signed: op is SignExtendI32);
      case AddI64(:final left, :final right):
        final base = _read(left, _tmp);
        if (_immediate(right) case final n?) {
          a.lea(d, Memory(base, offset: n));
        } else {
          a.lea(d, Memory(base, index: _read(right, _other)));
        }
      case XorI64(:final left, :final right):
        _logic(d, left, right, .xor);
      case OrI64(:final left, :final right):
        _logic(d, left, right, .or);
      case AndI64(:final left, :final right):
        _logic(d, left, right, .and);
      case ShiftLeftI64(:final left, :final right):
        _shiftLeft(d, left, right);
      case SubI64(:final left, :final right):
        _subtract(d, left, right);
      case MulI64(:final left, :final right):
        _multiply(d, left, right);
      case UnsignedDivideI64(:final left, :final right):
        _divide(d, left, right);
      case SubProductI64(:final from, :final left, :final right):
        _subProduct(d, from, left, right);
      case CompareI64():
        final condition = _compare(op);
        a
          ..setByte(d, condition)
          ..extendByte(d, d);
      case SelectI64(:final condition, :final ifTrue, :final ifFalse):
        final holds = _condition(condition);
        if (alloc.locations[ifTrue] == Location.inRegister(d)) {
          a.moveIf(holds.inverse, d, _read(ifFalse, _other));
        } else {
          _into(d, ifFalse);
          a.moveIf(holds, d, _read(ifTrue, _other));
        }
      case StackSpace():
        a.lea(d, Memory(_sp, offset: alloc.buffers[id]!));
      case DataAddress(:final symbol):
        final at = isolated[symbol];
        if (at != 0) {
          a.lea(
            d,
            at == null ? Memory.relative(symbol) : Memory(15, offset: at),
          );
        }
      case FrameAddress():
        a.mov(d, _fp);
      case LoadReference(:final address, :final offset):
        a.load(d, Memory(_read(address, _tmp), offset: offset));
      case LoadWord() ||
          CallAddress() ||
          CallDirect() ||
          StoreWord() ||
          ConstI64() ||
          RetainReference():
        throw StateError('Not a computed value: $op');
    }
  }

  void _subtract(int d, ValueId left, ValueId right) {
    if (_immediate(right) case final n? when X64Assembler.isImmediate(-n)) {
      a.lea(d, Memory(_read(left, _tmp), offset: -n));
    } else {
      _into(_tmp, left);
      a.binary(.sub, _tmp, _read(right, _other));
      _copy(d, _tmp);
    }
  }

  void _subProduct(int d, ValueId from, ValueId left, ValueId right) {
    if (alloc.constants[right] case final n?
        when X64Assembler.isImmediate(-n)) {
      final base = _read(from, _tmp), index = _read(left, _other);
      if (_shift(-n) case final shift? when shift <= 3) {
        a.lea(d, Memory(base, index: index, shift: shift));
      } else {
        a.imulImmediate(_other, index, -n);
        a.lea(d, Memory(base, index: _other));
      }
    } else {
      _multiply(_other, left, right);
      _into(d, from);
      a.binary(.sub, d, _other);
    }
  }

  void _divide(int d, ValueId left, ValueId right) {
    if (_shift(alloc.constants[right]) case final shift?) {
      _into(d, left);
      a.shiftImmediate(.shr, d, shift);
    } else {
      _into(_ax, left);
      a
        ..binary(.xor, _dx, _dx)
        ..divideUnsigned(_read(right, _other));
      _copy(d, _ax);
    }
  }

  void _multiply(int d, ValueId left, ValueId right) {
    if (_immediate(right) case final n?) {
      a.imulImmediate(d, _read(left, _tmp), n);
      return;
    }
    final r = _read(right, _tmp);
    if (d == r) {
      a.imul(d, _read(left, _other));
    } else {
      _into(d, left);
      a.imul(d, r);
    }
  }

  int? _immediate(ValueId id) => switch (alloc.constants[id]) {
    final n? when X64Assembler.isImmediate(n) => n,
    _ => null,
  };

  X64Condition _compare(CompareI64 op) {
    final l = op.left, r = op.right;
    final n = _read(l, _tmp);
    if (_immediate(r) case final bits?) {
      if (bits == 0) {
        a.test(n, n);
      } else {
        a.binaryImmediate(.cmp, n, bits);
      }
    } else {
      a.binary(.cmp, n, _read(r, _other));
    }
    return switch (op) {
      EqualI64() => .equal,
      SignedLessI64() => .less,
      UnsignedLessI64() => .below,
    };
  }

  X64Condition _condition(ValueId id) {
    if (alloc.comparisons[id] case final op?) return _compare(op);
    final r = _read(id, _tmp);
    a.test(r, r);
    return .notEqual;
  }

  CodeLabel? _epilogue;

  void _transfer(Transfer end, BlockId? next, X64Condition? comparison) {
    switch (end) {
      case Return(:final value):
        if (alloc.tailCalls.contains(value)) return;
        _move(alloc.moveOf(value, .inRegister(_result(function.signature))));
        if (_epilogue case final label?) {
          a.jump(label);
        } else {
          // Restoring the saved bank and returning take at least five
          // bytes, even when two pops need no stack adjustment.
          if (alloc.saved.isNotEmpty) a.bind(_epilogue = CodeLabel());
          _leave();
          a.ret();
        }
      case Jump(:final edge):
        _moveAll(alloc.edgeMoves(edge));
        if (edge.block != next) a.jump(labels[edge.block]!);
      case Branch(:final condition, :final yes, :final no):
        final holds = comparison ?? _condition(condition);
        final (taken, rest, test) = yes.block == next
            ? (no, yes, holds.inverse)
            : (yes, no, holds);
        final moves = alloc.edgeMoves(taken);
        if (moves.isEmpty) {
          a.jumpIf(test, labels[taken.block]!);
        } else {
          final skip = CodeLabel();
          a.jumpIf(test, skip, holds: false);
          _moveAll(moves);
          a.jump(labels[taken.block]!);
          a.bind(skip);
        }
        _moveAll(alloc.edgeMoves(rest));
        if (rest.block != next) a.jump(labels[rest.block]!);
    }
  }
}
