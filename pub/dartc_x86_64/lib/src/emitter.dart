part of '../dartc_x86_64.dart';

/// A constant power of two needs no implicit RDX:RAX dividend.
int? _shift(int? bits) => bits != null && bits > 0 && bits & (bits - 1) == 0
    ? bits.bitLength - 1
    : null;

/// Compiles one LIR function using the System V AMD64 calling convention.
Fragment compileFunction(
  LirFunction function,
  String symbol,
  String Function(Declaration) symbolOf, {
  Map<String, int> isolated = const {},
  bool frameRoots = false,
}) =>
    _Emitter(function, symbolOf, isolated, frameRoots: frameRoots).emit(symbol);

/// Supply the ordinary System V result without establishing a call frame.
Fragment? inlineFragment(LirFunction function, Map<String, int> isolated) {
  final emitter = _Emitter(
    function,
    (d) => d.name,
    isolated,
    fallThrough: true,
  );
  if (!emitter.alloc.canFallThrough) return null;
  return emitter.emit('');
}

final class _Emitter(
  final LirFunction function,
  final String Function(Declaration) symbolOf,
  final Map<String, int> isolated, {
  final bool fallThrough = false,
  final bool frameRoots = false,
}) {
  final a = X64Assembler();
  late final alloc = RegisterAllocation(
    function,
    isolated.isNotEmpty ? _local : _ordinary,
    isolated: isolated,
    isolate: 15,
    direct: fallThrough
        ? (offset, _) => X64Assembler.isImmediate(offset)
        : null,
    immediateCopies: true,
    frameRoots: frameRoots,
  );
  late final _nonzeroScans = _guardedScans(function);
  late final relative = _relativeBases();
  late final labels = {
    for (final block in function.blocks) block.id: CodeLabel(),
  };
  late final bytes =
      (8 * (alloc.saved.length + alloc.slots) + alloc.bufferBytes + 15) & -16;
  late final localBytes = bytes - 8 * alloc.saved.length;
  late final framed = alloc.needsFrame;

  Fragment emit(String symbol) {
    _enter();
    final blocks = fallThrough ? _fallThrough() : alloc.layout();
    for (final (i, block) in blocks.indexed) {
      a.bind(labels[block.id]!);
      _zero = null;
      final ops = block.definitions;
      X64Condition? comparison;
      for (var j = 0; j < ops.length; j++) {
        var (id, op) = ops[j];
        final after = _combine(ops, j);
        if (after != j) {
          j = after - 1;
          continue;
        }
        final indexed = _address(ops, j);
        if (indexed != null) {
          (id, op) = ops[++j];
          if (op is StoreWord) {
            _storeAt(op.value, op.width, indexed);
            continue;
          }
        }
        if (!alloc.needed(id, op)) continue;
        if (block.end case Branch(:final condition)
            when j + 1 == ops.length &&
                alloc.uses(id) == 1 &&
                condition == id) {
          comparison = _branchOnArithmetic(op);
          if (comparison != null) break;
        }
        if (op is! LoadWord) {
          _operation(id, op);
          // SUB sets ZF from the same word the branch would test.
          // Moving the result to its allocated place leaves ZF intact.
          if (block.end case Branch(:final condition)
              when j + 1 == ops.length &&
                  condition == id &&
                  op is SubI64 &&
                  _immediate(op.right) == null) {
            comparison = .notEqual;
          }
          continue;
        }
        final source = indexed ?? _access(op.address, op.offset);
        if (alloc.wordUpdate(ops, j) case final update? when indexed == null) {
          a.binaryAt(
            update.operation.opcode,
            source,
            _read(update.mask, _other),
          );
          j += 2;
          continue;
        }
        if (block.end case Branch(:final condition) when alloc.uses(id) == 1) {
          comparison = _branchAt(id, op.width, source, condition, ops, j);
          if (comparison != null) break;
        }
        if (op.width == .word) {
          final folded = _arithmeticAt(id, source, ops, j);
          if (folded != j) {
            j = folded;
            continue;
          }
        }
        final at = alloc.locations[id]!;
        final dst = at.isRegister ? at.register : _tmp;
        a.loadWidth(_width(op.width), dst, source);
        if (!at.isRegister) _store(_tmp, at.slot);
      }
      _transfer(block.end, blocks.elementAtOrNull(i + 1)?.id, comparison);
    }
    return Fragment.assembled(symbol, a.finish().text);
  }

  Memory get _incoming =>
      framed ? const Memory(_fp, offset: 16) : const Memory(_sp, offset: 8);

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
      // PUSH reserves and touches a single word in one byte.
      if (localBytes == 8) {
        a.push(_ax);
      } else {
        for (var left = localBytes; left > 0; left -= 4096) {
          a.binaryImmediate(.sub, _sp, left > 4096 ? 4096 : left);
          if (bytes > 4096) a.store(_ax, const Memory(_sp));
        }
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
    if (saved.isEmpty || saved.length == 1 && localBytes != 8) {
      if (saved.isNotEmpty) a.load(saved.single, _place(0));
      a.leave();
      return;
    }
    // R11 is scratch, including on a tail transfer. Preserve RAX.
    if (localBytes == 8) {
      a.pop(_other);
    } else if (localBytes != 0) {
      a.lea(_sp, _place(saved.length - 1));
    }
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
    } else if (from == null && bits == -1 && d < _xmm) {
      a.binaryImmediate(.or, d, -1);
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

  /// A single use in the next instruction can read the field directly
  /// when the other operand already occupies the result register.
  void _storeAt(ValueId value, AccessWidth width, Memory at) {
    if (_immediate(value) case final bits?) {
      a._storeImmediate(width, bits, at);
    } else {
      a.storeWidth(_width(width), _read(value, _other), at, scratch: 0);
    }
  }

  void _operation(ValueId id, WordOp op) {
    switch (op) {
      case SpinHint():
        a._pause();
        return;
      case ReleaseWord(:final address, :final value):
        // An aligned store is a release on x86-64.
        _storeAt(value, .word, Memory(_read(address, _tmp)));
        return;
      case RetainReference():
        return;
      case LoadAcquire32(:final address):
        // Aligned loads have acquire ordering under x86 TSO.
        final at = alloc.locations[id];
        final result = at != null && at.isRegister ? at.register : _tmp;
        a.loadWidth(.u32, result, _access(address, 0));
        _write(id, result);
        return;
      case StoreWord(:final address, :final value, :final width, :final offset):
        _storeAt(value, width, _access(address, offset));
        return;
      case CallDirect(
        :final target,
        :final arguments,
        :final signature,
        :final variadic,
      ):
        if (target == nextTicket) {
          a._takeTicket(_read(arguments.single, _tmp));
          if (alloc.tailCalls.contains(id)) {
            _leave();
            a.ret();
          } else {
            _write(id, _ax);
          }
          return;
        }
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
      case CallAddress():
        _indirectCall(id, op);
        return;
      default:
        break;
    }
    final at = alloc.locations[id]!;
    final d = at.isRegister
        ? at.register
        : alloc.doubles.contains(id)
        ? _floatTemp
        : _tmp;
    final flags = _compute(d, id, op);
    if (!at.isRegister) _store(d, at.slot);
    _zero = flags ? (id, a.offset) : null;
  }

  late final _frame = a.managedFrame({
    for (final (i, reg) in alloc.saved.indexed) reg: -_place(i).offset,
  }, (slot) => -_slot(slot).offset);

  /// Whether ZF now tells whether the result is zero.
  bool _compute(int d, ValueId id, WordOp op) {
    switch (op) {
      case CopyI64(:final value):
        _into(d, value);
      case SignedI64ToF64(:final value):
        a.intToFloat(d - _xmm, _read(value, _tmp));
      case ConvertFloat(:final value, :final narrow):
        a.sse(
          narrow ? .cvtsd2ss : .cvtss2sd,
          d - _xmm,
          _read(value, _floatTemp) - _xmm,
        );
      case SqrtF64(:final value):
        a.sse(.sqrtsd, d - _xmm, _read(value, _floatTemp) - _xmm);
      case RotateRightI64(:final value, :final bits):
        _into(d, value);
        a.shiftImmediate(.ror, d, bits);
      case ShiftRightI64(:final value, :final bits, :final signed):
        _into(d, value);
        a.shiftImmediate(signed ? .sar : .shr, d, bits);
      case PopulationI64(:final value):
        _population(d, value);
      case CountZerosI64(:final value, :final trailing):
        final fallback = _nonzeroScans.contains(id) ? null : _other;
        a._countZeros(d, _read(value, _tmp), fallback, trailing: trailing);
      case ZeroExtendI32(:final value) || SignExtendI32(:final value):
        a.extend32(d, _read(value, _tmp), signed: op is SignExtendI32);
      case AddI64(:final left, :final right):
        return _add(d, left, right);
      case XorI64(:final left, :final right):
        _logic(d, left, right, .xor);
      case OrI64(:final left, :final right):
        _logic(d, left, right, .or);
      case AndI64(:final left, :final right):
        _logic(d, left, right, .and);
      case ShiftLeftI64(:final left, :final right):
        _shiftLeft(d, left, right);
      case SubI64(:final left, :final right):
        return _subtract(d, left, right);
      case MulI64(:final left, :final right):
        _multiply(d, left, right);
      case UnsignedDivideI64(:final left, :final right):
        _divide(d, left, right);
      case SubProductI64(:final from, :final left, :final right):
        _subProduct(d, from, left, right);
      case CompareI64():
        _boolean(d, _compare(op));
      case SelectI64(:final condition, :final ifTrue, :final ifFalse):
        _choose(d, condition, ifTrue, ifFalse);
      case StackArguments(:final outgoing):
        a.lea(d, outgoing == 0 ? _incoming : const Memory(_sp));
      case StackSpace():
        a.lea(d, Memory(_sp, offset: alloc.buffers[id]!));
      case DataAddress(:final symbol):
        _dataAddress(d, id, symbol);
      case FrameAddress():
        a.mov(d, _fp);
      case ThreadPointer():
        a.threadPointer(d);
      case AcquireWord(:final address):
        a.load(d, Memory(_read(address, _tmp)));
      case LoadReference(:final address, :final offset):
        a.load(d, _access(address, offset));
      case SpinHint() ||
          ReleaseWord() ||
          LoadWord() ||
          LoadAcquire32() ||
          CallAddress() ||
          CallDirect() ||
          StoreWord() ||
          ConstI64() ||
          RetainReference():
        throw StateError('Not a computed value: $op');
    }
    return false;
  }

  void _divide(int d, ValueId left, ValueId right) {
    if (_shift(alloc.constants[right]) case final shift?) {
      _into(d, left);
      a.shiftImmediate(.shr, d, shift);
    } else {
      _into(_ax, left);
      a
        .._reg(0x31, _dx, _dx, wide: false)
        ..divideUnsigned(_read(right, _other));
      _copy(d, _ax);
    }
  }

  void _multiply(int d, ValueId left, ValueId right) {
    if (_immediate(right) case final n?) {
      final value = _read(left, _tmp);
      if (_shift(n - 1) case final shift? when shift <= 3) {
        a.lea(d, Memory(value, index: value, shift: shift));
      } else {
        a.imulImmediate(d, value, n);
      }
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

  void _boolean(int d, X64Condition condition) {
    a
      ..setByte(d, condition)
      ..extendByte(d, d);
  }

  X64Condition _compare(CompareI64 op) {
    final l = op.left, r = op.right;
    // An immediate is compared as the right operand, in reversed order.
    if (_immediate(l) != null && _immediate(r) == null) {
      return switch (_compare(switch (op) {
        EqualI64() => EqualI64(r, l),
        SignedLessI64() => SignedLessI64(r, l),
        UnsignedLessI64() => UnsignedLessI64(r, l),
      })) {
        .less => .greater,
        .below => .above,
        final equal => equal,
      };
    }
    final flagged = op is EqualI64 && _zero == (l, a.offset);
    final n = _read(l, _tmp);
    if (_immediate(r) case final bits?) {
      if (bits == 0) {
        if (!flagged) a.test(n, n);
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

  CodeLabel? _epilogue;

  /// The value whose zero test ZF holds. A store after it keeps the flags.
  (ValueId, int)? _zero;

  void _transfer(Transfer end, BlockId? next, X64Condition? comparison) {
    switch (end) {
      case Return(:final value):
        if (alloc.tailCalls.contains(value)) return;
        if (end.rest.isEmpty) {
          _move(alloc.moveOf(value, .inRegister(_result(function.signature))));
        } else {
          _moveAll(alloc.returnMoves(end));
        }
        if (fallThrough) return;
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
