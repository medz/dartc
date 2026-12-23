part of '../dartc_x86_64.dart';

/// A constant power of two needs no implicit RDX:RAX dividend.
int? _shift(int? bits) => bits != null && bits > 0 && bits & (bits - 1) == 0
    ? bits.bitLength - 1
    : null;

/// Compiles one LIR function that calls others by the convention [abi].
Fragment compileFunction(
  LirFunction function,
  String symbol,
  String Function(Declaration) symbolOf, {
  Map<String, int> isolated = const {},
  bool frameRoots = false,
  X64Abi abi = .systemV,
}) => emitSplit(
  separateProducts(function),
  _files[(abi, false)]!,
  symbol,
  symbolOf,
  (function, symbol, symbolOf, last) => _Emitter(
    holdConstants(function, _needsRegister),
    symbolOf,
    isolated,
    abi,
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
  final Map<String, int> isolated,
  final X64Abi abi, {
  final BlockId? last,
  final bool frameRoots = false,
}) {
  late final a = X64Assembler(abi: abi);
  late final alloc = RegisterAllocation(
    function,
    _files[(abi, isolated.isNotEmpty)]!,
    isolated: isolated,
    isolate: _isolate,
    immediateCopies: true,
    frameRoots: frameRoots,
  );
  late final _nonzeroScans = _guardedScans(function);

  /// The words whose high half is zero.
  late final _narrow = () {
    final narrow = <ValueId>{};
    bool isNarrow(ValueId v) => switch (alloc.constants[v]) {
      final n? => n.toUnsigned(32) == n,
      null => narrow.contains(v),
    };
    for (final b in function.blocks) {
      for (final (id, op) in b.definitions) {
        if (switch (op) {
          LoadWord(:final width) => width != .word,
          ZeroExtendI32() ||
          LoadAcquire32() ||
          Comparison() ||
          PopulationI64() ||
          CountZerosI64() => true,
          ShiftRightI64(:final value, :final bits, signed: false) =>
            bits >= 32 || isNarrow(value),
          AndI64(:final left, :final right) =>
            isNarrow(left) || isNarrow(right),
          OrI64(:final left, :final right) ||
          XorI64(
            :final left,
            :final right,
          ) => isNarrow(left) && isNarrow(right),
          _ => false,
        }) {
          narrow.add(id);
        }
      }
    }
    return narrow;
  }();
  late final relative = _relativeBases();
  late final blocks = alloc.layout(last: last);
  late final labels = {for (final block in blocks) block.id: CodeLabel()};
  late final _floatRight = abi._floatRight, _floatTemp = abi._floatTemp;

  /// The preserved registers that the frame saves, vectors first.
  late final _vectors = alloc.saved.where((r) => r >= _xmm).toList();
  late final _saved = alloc.saved.where((r) => r < _xmm).toList();
  late final _savedWords = 2 * _vectors.length + _saved.length;
  late final bytes =
      (8 * (_savedWords + alloc.slots) + alloc.bufferBytes + 15) & -16;
  late final localBytes = bytes - 8 * _savedWords;

  /// Whether the function has its frame from the start to the end, as the
  /// tables of Windows describe it.
  late final framed =
      alloc.needsFrame && (abi == .windows || alloc.framedCall == null);

  /// The instructions that build the frame.
  final _steps = <FrameStep>[];

  /// The return address of each caught call with its handler, the handlers
  /// that start with moves, and the last return address.
  final _handlers = <(int, CodeLabel)>[];
  final _landings = <(CodeLabel, Edge)>[];
  var _returned = 0;

  Fragment emit(String symbol) {
    if (framed) _enter();
    _moveAll(alloc.entryMoves);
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
          if (op is LoadLanes || op is StoreLanes) {
            _lanesAt(id, op, indexed);
            continue;
          }
          if (op is LoadReference) op = LoadWord(op.address, .word, op.offset);
        }
        if (!alloc.needed(id, op)) continue;
        comparison = _branchOn(block.end, ops, j);
        if (comparison != null) break;
        if (op is! LoadWord) {
          _operation(id, op);
          // SUB and CMPXCHG set ZF from the same word the branch would
          // test. Moving the result to its place leaves ZF intact.
          if (block.end case Branch(:final condition)
              when j + 1 == ops.length &&
                  condition == id &&
                  (op is SubI64 && _immediate(op.right) == null ||
                      op is TryLock32)) {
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
        final double = alloc.doubles.contains(id);
        final dst = at.isRegister ? at.register : (double ? _floatTemp : _tmp);
        double
            ? a.load(dst - _xmm, source, float: true)
            : a.loadWidth(_width(op.width), dst, source);
        if (!at.isRegister) _store(dst, at);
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
    return _place(_savedWords + at.slot!);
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
    } else if (alloc.doubles.contains(value) && width == .word) {
      a.store(_read(value, _floatTemp) - _xmm, at, float: true);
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
      // A discarded result still takes or releases the word.
      case ReleaseLock32(:final address) when alloc.locations[id] == null:
        a.decrement32(_access(address, 0));
        _zero = null;
        return;
      case TryLock32() when alloc.locations[id] == null:
        _compute(_ax, id, op);
        _zero = null;
        return;
      case CallDirect(
        :final target,
        :final arguments,
        :final signature,
        :final variadic,
      ):
        if (!framed && id == alloc.framedCall) _enter();
        _moveAll(alloc.shelve(id));
        _moveAll(alloc.argumentMoves(arguments, signature));
        if (target == compareExchange) {
          a._exchangeWord();
          if (alloc.tailCalls.contains(id)) {
            if (framed) _leave();
            a.ret();
          } else {
            _called(id, signature);
          }
          return;
        }
        if (variadic) _nameFloats(signature);
        if (alloc.tailCalls.contains(id)) {
          if (framed) _leave();
          a.tailCall(symbolOf(target));
          return;
        }
        a.call(symbolOf(target));
        _called(id, signature);
        return;
      case CallAddress():
        _indirectCall(id, op);
        return;
      case StoreLanes(:final address) || LoadLanes(:final address):
        return _lanesAt(id, op, _access(address, 0));
      case LaneOp():
        return _makeLanes(id, op);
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
    for (final (i, reg) in _saved.indexed)
      reg: -_place(2 * _vectors.length + i).offset,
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
          BinaryF64():
        _onDoubles(d, op);
      case RotateRightI64(:final value, :final bits):
        _into(d, value);
        a.shiftImmediate(.ror, d, bits);
      case ShiftRightI64(:final value, :final bits, :final signed):
        _into(d, value);
        a.shiftImmediate(signed ? .sar : .shr, d, bits);
        return bits != 0;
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
        return _logic(d, left, right, .xor);
      case OrI64(:final left, :final right):
        return _logic(d, left, right, .or);
      case AndI64(:final left, :final right):
        return _logic(d, left, right, .and);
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
      case Comparison():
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
      case TryLock32(:final address):
        // CMPXCHG compares with EAX and leaves the word it found there.
        // The allocator keeps EAX and EDX free as for a division, so EDX
        // holds the replacement and ZF tells whether the lock was taken.
        final base = _read(address, _tmp);
        a
          .._reg(0x31, _ax, _ax, wide: false)
          ..lea32(_dx, const Memory(_ax, offset: 1))
          ..compareExchange32(Memory(base), _dx);
        _copy(d, _ax);
        return true;
      case ReleaseLock32(:final address):
        // XADD leaves the word it found. A branch alone decrements in place.
        final base = _read(address, _tmp);
        a
          ..constant(_other, 0xffffffff)
          ..exchangeAdd32(Memory(base), _other)
          ..lea32(d, const Memory(_other, offset: -1));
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

  X64Condition _compare(Comparison op) => switch (op) {
    CompareI64() => _compareWords(op),
    LessF64() => _compareDoubles(op),
  };

  X64Condition _compareDoubles(LessF64 op) {
    final n = _read(op.left, _floatTemp), m = _read(op.right, _floatRight);
    // An unordered comparison sets the carry.
    a.sse(.ucomisd, m - _xmm, n - _xmm);
    return op.orEqual ? .aboveOrEqual : .above;
  }

  X64Condition _compareWords(CompareI64 op) {
    final l = op.left, r = op.right;
    // An immediate is compared as the right operand, in reversed order.
    if (_immediate(l) != null && _immediate(r) == null) {
      return switch (_compareWords(switch (op) {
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
    final n = _read(l, _tmp), bits = _immediate(r);
    final narrow =
        _narrow.contains(l) && (bits == null ? _narrow.contains(r) : bits >= 0);
    if (bits == null) {
      a.binary(.cmp, n, _read(r, _other), narrow: narrow);
    } else if (bits != 0) {
      a.binaryImmediate(.cmp, n, bits, narrow: narrow);
    } else if (!flagged) {
      a.test(n, n, narrow: narrow);
    }
    return switch (op) {
      EqualI64() => .equal,
      // Neither is negative as a whole word.
      SignedLessI64() => narrow ? .below : .less,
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
          if (framed) _leave();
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
