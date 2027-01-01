part of '../dartc_x86_64.dart';

/// A constant power of two needs no implicit RDX:RAX dividend.
int? _shift(int? bits) => bits != null && bits > 0 && bits & (bits - 1) == 0
    ? bits.bitLength - 1
    : null;

/// Whether the accesses at [offsets] from an address that is [delta] from the
/// isolate take no more bytes with the distance in each than after one LEA,
/// which has three bytes besides its displacement. The isolate is in R15, so
/// an access that had no prefix gets one. Each is counted as if it had none.
bool _sharesShorter(int delta, List<int> offsets) {
  int bytes(int displacement) => displacement == 0
      ? 0
      : displacement.bitLength < 8
      ? 1
      : 4;
  var growth = -3 - bytes(delta);
  for (final offset in offsets) {
    growth += 1 + bytes(delta + offset) - bytes(offset);
  }
  return growth <= 0;
}

/// Compiles one LIR function that calls others by the convention [abi]. Only
/// [fused] code takes the instructions that [fusedProbe] asks for.
Fragment compileFunction(
  LirFunction function,
  String symbol,
  String Function(Declaration) symbolOf, {
  Map<String, int> isolated = const {},
  bool fused = false,
  X64Abi abi = .systemV,
}) => emitSplit(
  fused ? function : separateProducts(function),
  _files[(abi, false)]!,
  symbol,
  symbolOf,
  (function, symbol, symbolOf, last) => _Emitter(
    joinHalves(sinkOperands(holdConstants(function, _needsRegister))),
    symbolOf,
    isolated,
    abi,
    last: last,
  ).emit(symbol),
);

/// A constant beyond 32 bits is no immediate, and a double never is one. A
/// move masks a word with its low half.
bool _needsRegister(int bits, {required bool floating}) => floating
    ? bits != 0
    : bits != bits.toSigned(32) && bits & (bits - 1) != 0 && bits != _low;

const _low = 0xffffffff;

final class _Emitter(
  final LirFunction function,
  final String Function(Declaration) symbolOf,
  final Map<String, int> isolated,
  final X64Abi abi, {
  final BlockId? last,
}) {
  late final a = X64Assembler(abi: abi);
  late final alloc = RegisterAllocation(
    function,
    _files[(abi, isolated.isNotEmpty)]!,
    isolated: isolated,
    isolate: _isolate,
    direct: (offset, _) => X64Assembler.isImmediate(offset),
    directPays: _sharesShorter,
    immediateCopies: true,
  );
  late final _nonzeroScans = _guardedScans(function);

  late final _narrow = _narrowWords(function, alloc.constants);
  late final relative = _relativeBases();
  late final blocks = alloc.layout(last: last, nearer: true);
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
      alloc.needsFrame && (abi == .windows || alloc.framedCalls.isEmpty);

  /// Whether the frame stands only around [call]. The return address is on the
  /// stack without one.
  bool _hasOwnFrame(ValueId call) =>
      !framed && alloc.framedCalls.contains(call) && !alloc.returnsOnly(call);

  /// The instructions that build the frame.
  final _steps = <FrameStep>[];

  /// The block that the instructions are for, and those in innermost loops.
  late BasicBlock _here = blocks.first;
  late final _inLoops = _innermost(function.dominators.loops);

  /// The handlers that have code of their own.
  final _landings = <(CodeLabel, Edge)>[];

  Fragment emit(String symbol) {
    if (framed) _enter();
    _moveAll(alloc.entryMoves);
    for (final (i, block) in blocks.indexed) {
      a.bind(labels[block.id]!);
      _here = block;
      if (alloc.caught.contains(block.id)) _regainStack();
      _zero = null;
      final ops = block.definitions;
      X64Condition? comparison;
      for (var j = 0; j < ops.length; j++) {
        var (id, op) = ops[j];
        comparison = _endWith(block.end, ops, j);
        if (comparison != null) break;
        final after = _combine(ops, j);
        if (after != j) {
          j = after - 1;
          continue;
        }
        final indexed = _address(ops, j);
        if (indexed != null) {
          // A sum is between the two if the access is farther.
          (id, op) = ops[++j];
          if (op is AddI64) (id, op) = ops[++j];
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
          _update(source, update);
          j = update.next - 1;
          continue;
        }
        if (block.end case Branch(:final condition) when alloc.uses(id) == 1) {
          comparison = _branchAt(id, op.width, source, condition, ops, j);
          if (comparison != null) break;
        }
        j = _loadFrom(source, id, op.width, ops, j);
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

  void _copy(int d, int s, {bool narrow = false}) {
    if (d == s) return;
    if (d >= _xmm) {
      if (s >= _xmm) {
        a.sse(.movaps, d - _xmm, s - _xmm);
      } else {
        a.bitsToFloat(d - _xmm, s);
      }
    } else if (s >= _xmm) {
      a.floatToBits(d, s - _xmm);
    } else {
      a.mov(d, s, narrow: narrow);
    }
  }

  void _store(int r, Location at) => r < _xmm && at.slot != null
      ? a.spill(r, _slot(at))
      : a.store(r >= _xmm ? r - _xmm : r, _slot(at), float: r >= _xmm);

  void _load(int r, Location at, {bool narrow = false}) => r >= _xmm
      ? a.load(r - _xmm, _slot(at), float: true)
      : at.slot != null
      ? a.fill(r, _slot(at), narrow: narrow)
      : a.loadWidth(narrow ? .word32 : .word, r, _slot(at));

  void _constant(int d, int bits) {
    if (d < _xmm && _here.cold && bits > 0 && bits < 128) {
      a.shortConstant(d, bits);
    } else if (d < _xmm) {
      a.constant(d, bits);
    } else if (bits == 0) {
      a.sse(.pxor, d - _xmm, d - _xmm);
    } else {
      a.load(d - _xmm, _double(bits), float: true);
    }
  }

  /// Where the program has the double with [bits].
  Memory _double(int bits) {
    String digits(int half) => half.toRadixString(16).padLeft(8, '0');
    final high = digits(bits >>> 32), low = digits(bits & 0xffffffff);
    return .relative('$_doubles$high$low');
  }

  /// The place of a constant that arithmetic can read itself.
  Memory? _doubleAt(ValueId value) => switch (alloc.constants[value]) {
    null || 0 => null,
    final bits => _double(bits),
  };

  void _moveAll(List<Move> plan) {
    for (final move in sequenceMoves(plan)) {
      _move(move);
    }
  }

  // On a transfer the preceding condition has already been consumed.
  // Select operands still use MOV to preserve flags for CMOV.
  void _move(Move move) {
    final Move(:from, :bits, :to, :wide) = move;
    if (wide) return _moveLanes(from!, to);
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
        _load(scratch, at, narrow: _narrow.contains(value));
      }
    }
    return scratch;
  }

  void _into(int d, ValueId value) =>
      _copy(d, _read(value, d), narrow: _narrow.contains(value));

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
      // Nothing is read after this, so any register that has the word will do.
      final place = alloc.locations[value];
      final kept = place?.slot == null ? null : a.registerWith(_slot(place!));
      a.storeWidth(width, kept ?? _read(value, _other), at);
    }
  }

  void _operation(ValueId id, WordOp op) {
    switch (op) {
      // A discarded result still takes or releases the word.
      case ReleaseLock32(:final address) when alloc.locations[id] == null:
        a.decrement32(_access(address, 0));
        _zero = null;
        return;
      case TryLock32() when alloc.locations[id] == null:
        _compute(_ax, id, op);
        _zero = null;
        return;
      case ReleaseWord(:final address, :final value):
        // An aligned store is a release on x86-64.
        return _storeAt(value, .word, Memory(_read(address, _tmp)));
      case Prefetch(:final address):
        return a._memory(0x0f18, 1, _access(address, 0), wide: false);
      case RetainReference():
        return;
      case LoadAcquire32(:final address):
        // Aligned loads have acquire ordering under x86 TSO.
        final at = alloc.locations[id];
        final result = at != null && at.isRegister ? at.register : _tmp;
        a.loadWidth(.word32, result, _access(address, 0));
        _write(id, result);
        return;
      case SwapIsolate(:final value):
        return _swapIsolate(id, value);
      case StoreWord(:final address, :final value, :final width, :final offset):
        _storeAt(value, width, _access(address, offset));
        return;
      case CallDirect(:final target, :final arguments, :final signature):
        if (_hasOwnFrame(id)) _enter();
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
        final stops = alloc.stops.contains(id);
        if (alloc.tailCalls.contains(id) || stops && !framed) {
          if (framed) _leave();
          a.tailCall(symbolOf(target));
          return;
        }
        final outward = alloc.throwsOutward(id, op) && alloc.saved.length < 2;
        if (outward && alloc.saved.isNotEmpty) _loadSaved();
        a.call(symbolOf(outward ? throwOutward : target));
        a.called(op.line);
        _called(id, signature);
        return;
      case CallAddress():
        _indirectCall(id, op);
        return;
      case StoreLanes(:final address, :final offset) ||
          LoadLanes(:final address, :final offset):
        return _lanesAt(id, op, _access(address, offset));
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

  late final _frame = ManagedFrame(a.safepoints, abi.preserved, {
    for (final (i, reg) in _saved.indexed)
      reg: -_place(2 * _vectors.length + i).offset,
  }, (slot) => -_slot(.inSlot(slot)).offset);

  /// Whether ZF now tells whether the result is zero.
  bool _compute(int d, ValueId id, WordOp op) {
    final narrow = _narrow.contains(id);
    switch (op) {
      case CopyI64(:final value):
        _into(d, value);
      case SignedI64ToF64() ||
          ConvertFloat() ||
          SqrtF64() ||
          RoundF64() ||
          F64ToSignedI64() ||
          ProductF64() ||
          BinaryF64():
        _onDoubles(d, op);
      case LaneWord(:final value) || LaneSigns(:final value):
        _takeFrom(_readLanes(value, _floatTemp), d, op);
      case RotateRightI64(:final value, :final bits) ||
          RotateRightI32(:final value, :final bits):
        _into(d, value);
        a.shiftImmediate(.ror, d, bits, narrow: op is RotateRightI32);
      case ShiftRightI64():
        return _shiftRight(d, op);
      case PopulationI64(:final value):
        _population(d, value);
      case CountZerosI64(:final value, :final trailing):
        final fallback = _nonzeroScans.contains(id) ? null : _other;
        a._countZeros(d, _read(value, _tmp), fallback, trailing: trailing);
      case SwapBytesI64():
        _swapBytes(d, op);
      case ZeroExtendI32(:final value) || SignExtendI32(:final value):
        a.extend32(d, _read(value, _tmp), signed: op is SignExtendI32);
      case AddI64(:final left, :final right):
        return _add(d, left, right, narrow: narrow);
      case XorI64(:final left, :final right):
        return _logic(d, left, right, .xor, narrow: narrow);
      case OrI64(:final left, :final right):
        return _logic(d, left, right, .or, narrow: narrow);
      case AndI64(:final left, :final right):
        final word = _masked(op);
        if (word == null) return _logic(d, left, right, .and, narrow: narrow);
        a.extend32(d, _read(word, _tmp), signed: false);
      case ShiftLeftI64(:final left, :final right):
        _shiftLeft(d, id, left, right, narrow: narrow);
      case ShiftRightByI64(:final left, :final right, :final signed):
        _shiftByRegister(signed ? .sar : .shr, d, id, left, right);
      case SubI64(:final left, :final right):
        return _subtract(d, left, right, narrow: narrow);
      case MulI64(:final left, :final right):
        _multiply(d, left, right, narrow: narrow);
      case MultiplyHighI64():
        _multiplyHigh(d, op);
      case DivideI64():
        _divide(d, op);
      case SubProductI64():
        _subProduct(d, id, op);
      case Comparison():
        _boolean(d, _compare(op));
      case SelectI64(:final condition, :final ifTrue, :final ifFalse):
        _choose(d, condition, ifTrue, ifFalse, narrow: narrow);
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
      case TryLock32() || ReleaseLock32():
        return _onLock(d, op);
      case LoadReference(:final address, :final offset):
        a.load(d, _access(address, offset));
      default:
        throw StateError('Not a computed value: $op');
    }
    return false;
  }

  void _divide(int d, DivideI64 op) {
    final DivideI64(:left, :right) = op;
    if (op is SignedDivideI64) {
      _into(_ax, left);
      a.divideSigned(_read(right, _other));
      _copy(d, _ax);
    } else if (_shift(alloc.constants[right]) case final shift?) {
      _into(d, left);
      final narrow = _narrow.contains(left) && shift < 32;
      if (shift != 0) a.shiftImmediate(.shr, d, shift, narrow: narrow);
    } else {
      _into(_ax, left);
      a
        .._reg(0x31, _dx, _dx, wide: false)
        ..divideUnsigned(
          _read(right, _other),
          narrow: _narrow.contains(left) && _isNarrow(right),
        );
      _copy(d, _ax);
    }
  }

  bool _isNarrow(ValueId id) => switch (alloc.constants[id]) {
    final n? => n.toUnsigned(32) == n,
    null => _narrow.contains(id),
  };

  int? _immediate(ValueId id) => switch (alloc.constants[id]) {
    final n? when X64Assembler.isImmediate(n) => n,
    _ => null,
  };

  /// A constant that TEST can take.
  int? _mask(ValueId id) => alloc.constants[id] == _low ? _low : _immediate(id);

  void _boolean(int d, X64Condition condition) {
    a
      ..setByte(d, condition)
      ..extendByte(d, d);
  }

  X64Condition _compare(Comparison op) => switch (op) {
    CompareI64() => _compareWords(op),
    EqualF64() => _equalDoubles(op),
    LessF64() => _compareDoubles(op),
    JoinedTest() => throw StateError('No comparison depends on another: $op'),
  };

  /// Equal doubles leave all bits set, which is a NaN, and others leave zero.
  /// So one condition tells them apart, where UCOMISD needs two.
  X64Condition _equalDoubles(EqualF64 op) {
    final right = _read(op.right, _floatRight) - _xmm;
    _into(_floatTemp, op.left);
    a
      ..sse(.cmpeqsd, _floatTemp - _xmm, right)
      ..sse(.ucomisd, _floatTemp - _xmm, _floatTemp - _xmm);
    return .parity;
  }

  X64Condition _compareDoubles(LessF64 op) {
    final at = _doubleAt(op.left);
    final n = at == null ? _read(op.left, _floatTemp) : null;
    final m = _read(op.right, _floatRight) - _xmm;
    // An unordered comparison sets the carry.
    n == null ? a.sseAt(.ucomisd, m, at!) : a.sse(.ucomisd, m, n - _xmm);
    return op.orEqual ? .aboveOrEqual : .above;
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
      case Catch(next: final edge):
        _transfer(Jump(edge), next, null);
      case Stop():
        break;
      case Unreachable():
        a.breakpoint();
    }
  }
}
