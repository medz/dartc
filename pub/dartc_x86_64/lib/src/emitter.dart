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
}) => emitSplit(
  separateProducts(function),
  _ordinary,
  symbol,
  symbolOf,
  (function, symbol, symbolOf, last) => _Emitter(
    holdConstants(function, _needsRegister),
    symbolOf,
    isolated,
    last: last,
    frameRoots: frameRoots,
  ).emit(symbol),
);

/// A constant beyond 32 bits is no immediate, and a double never is one.
bool _needsRegister(int bits, {required bool floating}) =>
    floating ? bits != 0 : bits != bits.toSigned(32) && bits & (bits - 1) != 0;

final class _Emitter(
  final LirFunction function,
  final String Function(Declaration) symbolOf,
  final Map<String, int> isolated, {
  final BlockId? last,
  final bool frameRoots = false,
}) {
  final a = X64Assembler();
  late final alloc = RegisterAllocation(
    function,
    isolated.isNotEmpty ? _local : _ordinary,
    isolated: isolated,
    isolate: _isolate,
    immediateCopies: true,
    frameRoots: frameRoots,
  );
  late final _nonzeroScans = _guardedScans(function);
  late final relative = _relativeBases();
  late final blocks = alloc.layout(last: last);
  late final labels = {for (final block in blocks) block.id: CodeLabel()};
  late final bytes =
      (8 * (alloc.saved.length + alloc.slots) + alloc.bufferBytes + 15) & -16;
  late final localBytes = bytes - 8 * alloc.saved.length;
  late final framed = alloc.needsFrame;

  /// The return address of each caught call with its handler, the handlers
  /// that start with moves, and the last return address.
  final _handlers = <(int, CodeLabel)>[];
  final _landings = <(CodeLabel, Edge)>[];
  var _returned = 0;

  Fragment emit(String symbol) {
    _enter();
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
          if (op is LoadReference) op = LoadWord(op.address, .word, op.offset);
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
        if (!at.isRegister) _store(_tmp, at);
      }
      _transfer(block.end, blocks.elementAtOrNull(i + 1)?.id, comparison);
    }
    return _finish(symbol);
  }

  Memory get _incoming =>
      framed ? const Memory(_fp, offset: 16) : const Memory(_sp, offset: 8);

  Memory _place(int index) => Memory(_fp, offset: -8 * (index + 1));
  Memory _slot(Location at) {
    if (at.outgoingWord case final word?) return Memory(_sp, offset: 8 * word);
    if (at.incomingWord case final word?) {
      return Memory(_incoming.base, offset: _incoming.offset + 8 * word);
    }
    return _place(alloc.saved.length + at.slot!);
  }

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
    _moveAll(alloc.entryMoves);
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

  void _store(int r, Location at) =>
      a.store(r >= _xmm ? r - _xmm : r, _slot(at), float: r >= _xmm);

  void _load(int r, Location at) =>
      a.load(r >= _xmm ? r - _xmm : r, _slot(at), float: r >= _xmm);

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
      _store(_register(from!), to);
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
      _load(d, from);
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
        _load(scratch, at);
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
      _store(r, at);
    }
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
      case SwapIsolate(:final value):
        final next = _read(value, _tmp);
        a
          ..mov(_other, _isolate)
          ..mov(_isolate, next);
        _write(id, _other);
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
        _moveAll(alloc.shelve(id));
        _moveAll(alloc.argumentMoves(arguments, signature));
        if (target == compareExchange) {
          a._exchangeWord();
          if (alloc.tailCalls.contains(id)) {
            _leave();
            a.ret();
          } else {
            _called(id, signature);
          }
          return;
        }
        if (variadic) a.constant(_ax, signature.doubles.length);
        if (alloc.tailCalls.contains(id)) {
          _leave();
          a.tailCall(symbolOf(target));
          return;
        }
        a.call(symbolOf(target));
        _called(id, signature);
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
    if (!at.isRegister) _store(d, at);
    _zero = flags ? (id, a.offset) : null;
  }

  late final _frame = a.managedFrame({
    for (final (i, reg) in alloc.saved.indexed) reg: -_place(i).offset,
  }, (slot) => -_slot(.inSlot(slot)).offset);

  /// Whether ZF now tells whether the result is zero.
  bool _compute(int d, ValueId id, WordOp op) {
    switch (op) {
      case CopyI64(:final value):
        _into(d, value);
      case SignedI64ToF64() ||
          ConvertFloat() ||
          SqrtF64() ||
          RoundF64() ||
          F64ToSignedI64() ||
          LessF64() ||
          BinaryF64():
        _onDoubles(d, op);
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
      case ShiftRightByI64(:final left, :final right, :final signed):
        _shiftByRegister(signed ? .sar : .shr, d, left, right);
      case SubI64(:final left, :final right):
        return _subtract(d, left, right);
      case MulI64(:final left, :final right):
        _multiply(d, left, right);
      case MultiplyHighI64(:final left, :final right):
        _multiplyHigh(d, left, right);
      case UnsignedDivideI64(:final left, :final right):
        _divide(d, left, right);
      case SubProductI64():
        _subProduct(d, id, op);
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
      case LoadF64(:final address, :final offset):
        a.load(d - _xmm, _access(address, offset), float: true);
      case ThreadPointer():
        a.threadPointer(d);
      case AcquireWord(:final address):
        a.load(d, Memory(_read(address, _tmp)));
      case LoadReference(:final address, :final offset):
        a.load(d, _access(address, offset));
      default:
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
        _moveAll(alloc.returnMoves(end));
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
        final (
          taken,
          rest,
          test,
        ) = yes.block == next || alloc.prefersOther(yes, no, next)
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
      case Catch(next: final edge, :final handler):
        _handlers.add((_returned, _landing(handler)));
        _transfer(Jump(edge), next, null);
    }
  }
}
