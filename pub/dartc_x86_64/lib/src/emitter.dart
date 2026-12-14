part of '../dartc_x86_64.dart';

const _ax = X64Assembler.rax, _dx = X64Assembler.rdx;
const _sp = X64Assembler.rsp, _fp = X64Assembler.rbp;
const _tmp = X64Assembler.r10, _other = X64Assembler.r11;
const _xmm = 32, _floatTemp = _xmm + 15;
const _words = [
  X64Assembler.rdi,
  X64Assembler.rsi,
  _dx,
  X64Assembler.rcx,
  X64Assembler.r8,
  X64Assembler.r9,
];

/// The System V register subset. An indirect record result takes RDI.
bool fitsRegisters(int count, CallSignature signature) {
  final floats = signature.doubles.length;
  final result = signature.recordResult == 0 ? 0 : 1;
  return floats <= 8 && count - floats + result <= _words.length;
}

Iterable<(ValueId, int)> _arguments(
  List<ValueId> arguments,
  CallSignature signature,
) sync* {
  final indirect = signature.recordResult != 0;
  var word = indirect ? 1 : 0, floating = _xmm;
  for (final (i, value) in arguments.indexed) {
    yield (
      value,
      indirect && i == arguments.length - 1
          ? _words.first
          : signature.doubles.contains(i)
          ? floating++
          : _words[word++],
    );
  }
}

int _result(CallSignature signature) => signature.returnsDouble ? _xmm : _ax;

const preservedWords = [X64Assembler.rbx, 12, 13, 14, 15];

RegisterFile _registers({required bool divides, bool isolated = false}) {
  final kept = isolated ? preservedWords.sublist(0, 4) : preservedWords;
  return RegisterFile(
    words: [
      if (!divides) _ax,
      for (final r in _words)
        if (!divides || r != _dx) r,
      ...kept,
    ],
    doubles: [for (var r = _xmm; r < _floatTemp; r++) r],
    preserved: kept,
    preservedDoubles: const [],
    arguments: _arguments,
    result: _result,
  );
}

final _ordinary = _registers(divides: false),
    _division = _registers(divides: true),
    _local = _registers(divides: false, isolated: true),
    _localDivision = _registers(divides: true, isolated: true);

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
  );
  late final labels = {
    for (final block in function.blocks) block.id: CodeLabel(),
  };
  final points = <Safepoint>[];
  late final bytes =
      (8 * (alloc.saved.length + alloc.slots) + alloc.bufferBytes + 15) & -16;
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
        final indexed = op is SubProductI64 && j + 1 < ops.length
            ? _indexed(id, op, ops[j + 1])
            : null;
        if (indexed != null) (id, op) = ops[++j];
        if (op is! LoadWord) {
          _operation(id, op);
          continue;
        }
        if (alloc.uses(id) == 0) continue;
        final source =
            indexed ?? Memory(_read(op.address, _tmp), offset: op.offset);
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
        a.loadWidth(
          _width(op.width),
          at.isRegister ? at.register : _tmp,
          source,
        );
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
      // Keep each stack adjustment within the guard page.
      for (var left = bytes; left > 0; left -= 4096) {
        a.binaryImmediate(.sub, _sp, left > 4096 ? 4096 : left);
        if (bytes > 4096) a.store(_ax, const Memory(_sp));
      }
      for (final (i, r) in alloc.saved.indexed) {
        a.store(r, _place(i));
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
    for (final (i, r) in alloc.saved.indexed) {
      a.load(r, _place(i));
    }
    a.leave();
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
    for (final (:from, :bits, :to) in sequenceMoves(plan)) {
      if (!to.isRegister) {
        _store(_register(from!), to.slot);
      } else if (from == null) {
        _constant(_register(to), bits!);
      } else if (from.isRegister) {
        _copy(_register(to), _register(from));
      } else {
        _load(_register(to), from.slot);
      }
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

  void _operation(ValueId id, WordOp op) {
    switch (op) {
      case RetainReference():
        return;
      case StoreWord(:final address, :final value, :final width, :final offset):
        final at = Memory(_read(address, _tmp), offset: offset);
        if (_immediate(value) case final bits?) {
          a._storeImmediate(width, bits, at);
        } else {
          a.storeWidth(_width(width), _read(value, _other), at, scratch: 0);
        }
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
        op is ConstI64 ||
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
      case OrI64(:final left, :final right):
        if (alloc.locations[right] == Location.inRegister(d)) {
          a.binary(.or, d, _read(left, _other));
        } else {
          _into(d, left);
          a.binary(.or, d, _read(right, _other));
        }
      case ShiftLeftI64(:final left, :final right):
        const cx = X64Assembler.rcx;
        final count = alloc.locations[right];
        final save = d != cx && count != const Location.inRegister(cx);
        final result = d == cx || count == Location.inRegister(d) ? _tmp : d;
        _into(result, left);
        if (save) _copy(_other, cx);
        _into(cx, right);
        a.shiftByCl(.shl, result);
        if (save) _copy(cx, _other);
        _copy(d, result);
      case SubI64(:final left, :final right):
        if (_immediate(right) case final n? when X64Assembler.isImmediate(-n)) {
          a.lea(d, Memory(_read(left, _tmp), offset: -n));
        } else {
          _into(_tmp, left);
          a.binary(.sub, _tmp, _read(right, _other));
          _copy(d, _tmp);
        }
      case MulI64(:final left, :final right):
        _multiply(d, left, right);
      case UnsignedDivideI64(:final left, :final right):
        _divide(d, left, right);
      case SubProductI64(:final from, :final left, :final right):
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
      case EqualI64() || SignedLessI64():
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

  X64Condition _compare(WordOp op) {
    final (l, r) = switch (op) {
      EqualI64(:final left, :final right) ||
      SignedLessI64(:final left, :final right) => (left, right),
      _ => throw StateError('Not a comparison: $op'),
    };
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
    return op is EqualI64 ? .equal : .less;
  }

  X64Condition _condition(ValueId id) {
    if (alloc.comparisons[id] case final op?) return _compare(op);
    final r = _read(id, _tmp);
    a.test(r, r);
    return .notEqual;
  }

  void _transfer(Transfer end, BlockId? next, X64Condition? comparison) {
    switch (end) {
      case Return(:final value):
        if (alloc.tailCalls.contains(value)) return;
        _into(_result(function.signature), value);
        _leave();
        a.ret();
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
