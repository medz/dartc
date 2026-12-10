import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_object/dartc_object.dart';

import 'allocation.dart';
import 'encoding.dart';

/// Scratch registers, which hold a value only within one operation or move.
const _left = 16, _right = 17, _doubleScratch = d0 + 31;

/// A move into a place, of a value from a place or of a constant.
typedef _Move = ({Location? from, int? bits, Location to});

/// Emits [function] as the code of [symbol], which follows the AArch64
/// procedure call standard. Calls are made to the symbols [symbolOf] gives.
///
/// Where [far], a conditional branch skips over a branch to its target, which
/// reaches 128 MiB instead of 1 MiB.
final class FunctionEmitter(
  final LirFunction function,
  final String symbol,
  final String Function(Declaration) symbolOf, {
  final bool far = false,
}) {
  late final _allocation = Allocation(function);
  late final _framed =
      _allocation.calls ||
      _allocation.saved.isNotEmpty ||
      _allocation.slots > 0 ||
      _allocation.bufferBytes > 0;
  late final _bufferBase = 8 * (_allocation.saved.length + _allocation.slots);
  late final _extra = (_bufferBase + _allocation.bufferBytes + 15) & -16;
  late final _parameters = {
    for (final block in function.blocks) block.id: block.parameters,
  };
  final _words = <int>[];
  (ValueId value, int word)? _lastAdd;
  final _labels = <Object, int>{};
  final _fixups = <(int, Object, int, int Function(int))>[];
  final _calls = <CallSite>[];
  final _addresses = <AddressSite>[];

  /// The code, or null where a conditional branch does not reach its target
  /// and the function needs to be [far].
  Fragment? emit() {
    final blocks = function.blocks;
    for (final (i, block) in blocks.indexed) {
      _lastAdd = null;
      _labels[block.id.index] = _words.length;
      if (i == 0) _enter();
      for (final (id, operation) in block.definitions) {
        _operation(id, operation);
      }
      _transfer(block.end, blocks.elementAtOrNull(i + 1)?.id);
    }
    for (final (at, label, bits, encode) in _fixups) {
      final distance = _labels[label]! - at;
      if (distance.bitLength >= bits) {
        if (far) throw RangeError('A branch of $symbol reaches past 128 MiB.');
        return null;
      }
      _words[at] = encode(distance);
    }
    final code = ByteData(_words.length * 4);
    for (final (i, word) in _words.indexed) {
      code.setUint32(i * 4, word, .little);
    }
    return Fragment(symbol, code.buffer.asUint8List(), _calls, _addresses);
  }

  void _enter() {
    if (_framed) {
      _words
        ..add(pushFrame)
        ..add(addImmediate(frame, sp, 0));
      // Pages are touched in order, so a large frame meets the guard page.
      for (var left = _extra; left > 0; left -= 4096) {
        _words.add(
          left >= 4096
              ? subImmediate(sp, sp, 1, shifted: true)
              : subImmediate(sp, sp, left),
        );
        if (_extra > 4096) _words.add(store(zero, sp, 0));
      }
      for (final (i, register) in _allocation.saved.indexed) {
        _words.add(store(register, sp, i));
      }
    }
    _moveAll([
      for (final (parameter, register) in argumentRegisters(
        function.parameters,
        function.signature,
      ))
        if (_allocation.locations[parameter] case final to?)
          (from: .inRegister(register), bits: null, to: to),
    ]);
  }

  void _restoreFrame() {
    if (_framed) {
      for (final (i, register) in _allocation.saved.indexed) {
        _words.add(load(register, sp, i));
      }
      _words
        ..add(addImmediate(sp, frame, 0))
        ..add(popFrame);
    }
  }

  int _slot(Location at) => _allocation.saved.length + at.slot;

  void _constant(int register, int bits) {
    final word = register < d0 ? register : _left;
    _words.addAll(materialize(word, bits));
    if (word != register) _words.add(move(register, word));
  }

  /// The register that has [value], using [scratch] if it is not in one.
  int _read(ValueId value, int scratch) {
    if (_allocation.constants[value] case final bits?) {
      _constant(scratch, bits);
      return scratch;
    }
    final at = _allocation.locations[value]!;
    if (at.isRegister) {
      if ((at.register < d0) == (scratch < d0)) return at.register;
      _words.add(move(scratch, at.register));
    } else {
      _words.add(load(scratch, sp, _slot(at)));
    }
    return scratch;
  }

  /// The register in which to make [value].
  int _target(ValueId value) {
    final at = _allocation.locations[value]!;
    if (at.isRegister) return at.register;
    return _allocation.doubles.contains(value) ? _doubleScratch : _left;
  }

  void _write(ValueId value, int register) {
    final at = _allocation.locations[value];
    if (at == null) return;
    if (!at.isRegister) {
      _words.add(store(register, sp, _slot(at)));
    } else if (at.register != register) {
      _words.add(move(at.register, register));
    }
  }

  /// A constant that fits the 12 bits of an immediate operand.
  int? _small(ValueId value) => switch (_allocation.constants[value]) {
    final bits? when bits >= 0 && bits < 4096 => bits,
    _ => null,
  };

  void _operation(ValueId id, WordOp operation) {
    final isDead =
        _allocation.uses(id) == 0 &&
        operation is! CallDirect &&
        operation is! CallAddress &&
        operation is! StoreWord;
    if (isDead || operation is ConstI64) return;
    if (_allocation.comparisons.containsKey(id)) return;
    switch (operation) {
      case CopyI64(:final value):
        _write(id, _read(value, _left));
      case SignedI64ToF64(:final value):
        final d = _target(id);
        _words.add(signedToDouble(d, _read(value, _left)));
        _write(id, d);
      case SqrtF64(:final value):
        final d = _target(id);
        _words.add(sqrtDouble(d, _read(value, _doubleScratch)));
        _write(id, d);
      case SignExtendI32(:final value):
        final d = _target(id);
        _words.add(signExtendWord32(d, _read(value, _left)));
        _write(id, d);
      case ZeroExtendI32(:final value):
        final d = _target(id);
        _words.add(moveWord32(d, _read(value, _left)));
        _write(id, d);
      case AddI64(:final left, :final right):
        final d = _target(id);
        if (_small(right) case final bits?) {
          _words.add(addImmediate(d, _read(left, _left), bits));
        } else if (_small(left) case final bits?) {
          _words.add(addImmediate(d, _read(right, _left), bits));
        } else {
          _words.add(addRegisters(d, _read(left, _left), _read(right, _right)));
        }
        _lastAdd = (id, _words.length - 1);
        _write(id, d);
      case final SignedLessI64 comparison:
        final d = _target(id);
        _words.add(setIf(d, _compare(comparison)));
        _write(id, d);
      case SelectI64(:final condition, :final ifTrue, :final ifFalse):
        final holds = _condition(condition);
        final d = _target(id);
        _words.add(
          select(d, _read(ifTrue, _left), _read(ifFalse, _right), holds),
        );
        _write(id, d);
      case CallDirect(:final target, :final arguments, :final signature):
        final tail = _allocation.tailCalls.contains(id);
        _moveAll([
          for (final (argument, register) in argumentRegisters(
            arguments,
            signature,
          ))
            _moveOf(argument, .inRegister(register)),
        ]);
        if (tail) _restoreFrame();
        _calls.add(CallSite(_words.length * 4, symbolOf(target)));
        _words.add(tail ? branch(0) : call(0));
        if (!tail) _write(id, resultRegister(signature));
      case ConstI64():
        break;
      default:
        _nativeOperation(id, operation);
    }
  }

  void _nativeOperation(ValueId id, WordOp op) {
    switch (op) {
      case StoreWord(:final address, :final value, :final width, :final offset):
        final (base, scaled) = _memory(address, offset, width);
        _words.add(storeSized(_read(value, _right), base, width.bytes, scaled));
        return;
      case CallAddress(:final address, :final arguments):
        // x8 holds the target through parallel argument moves.
        final target = _read(address, 8);
        if (target != 8) _words.add(move(8, target));
        _moveAll([
          for (final (i, a) in arguments.indexed) _moveOf(a, .inRegister(i)),
        ]);
        _words.add(callRegister(8));
        _write(id, 0);
        return;
      default:
        break;
    }
    final d = _target(id);
    switch (op) {
      case StackSpace():
        final at = _bufferBase + _allocation.buffers[id]!;
        if (at >= 4096) {
          _words.add(addImmediate(d, sp, at >> 12, shifted: true));
        }
        if (at < 4096 || at & 4095 != 0) {
          _words.add(addImmediate(d, at < 4096 ? sp : d, at & 4095));
        }
      case DataAddress(:final symbol):
        _addresses.add(AddressSite(_words.length * 4, symbol));
        _words
          ..add(pageAddress(d))
          ..add(addImmediate(d, d, 0));
      case LoadWord(:final address, :final width, :final offset):
        final (base, scaled) = _memory(address, offset, width);
        _words.add(loadSized(d, base, width.bytes, scaled));
      case SubI64(:final left, :final right):
        _words.add(subRegisters(d, _read(left, _left), _read(right, _right)));
      case MulI64(:final left, :final right):
        _words.add(multiply(d, _read(left, _left), _read(right, _right)));
      case UnsignedDivideI64(:final left, :final right):
        _words.add(divideUnsigned(d, _read(left, _left), _read(right, _right)));
      case SubProductI64(:final from, :final left, :final right):
        _words.add(
          subtractProduct(
            d,
            _read(left, _left),
            _read(right, _right),
            _read(from, 8),
          ),
        );
      case IsZeroI64(:final value):
        _words
          ..add(compareImmediate(_read(value, _left), 0))
          ..add(setIf(d, .eq));
      default:
        throw StateError('Unexpected native operation $op');
    }
    _write(id, d);
  }

  /// A base register and an unsigned 12-bit scaled displacement.
  (int, int) _memory(ValueId address, int offset, AccessWidth width) {
    final base = _read(address, _left), scaled = offset ~/ width.bytes;
    if (offset >= 0 && scaled < 4096 && offset % width.bytes == 0) {
      return (base, scaled);
    }
    _words
      ..addAll(materialize(8, offset))
      ..add(addRegisters(8, base, 8));
    return (8, 0);
  }

  /// Compares the operands of [comparison] and gives the condition that holds
  /// where the left one is less.
  Condition _compare(SignedLessI64 comparison) {
    final SignedLessI64(:left, :right) = comparison;
    if (_small(right) case final bits?) {
      if (_lastAdd case (final value, final word)
          when bits == 0 && value == left && word == _words.length - 1) {
        _words[word] = settingAddFlags(_words[word]);
        // N is the sign of the wrapped sum, including on signed overflow.
        return .mi;
      }
      _words.add(compareImmediate(_read(left, _left), bits));
      return .lt;
    }
    if (_small(left) case final bits?) {
      _words.add(compareImmediate(_read(right, _left), bits));
      return .gt;
    }
    _words.add(compareRegisters(_read(left, _left), _read(right, _right)));
    return .lt;
  }

  /// Sets the flags from [value] and gives the condition that holds where it
  /// is true.
  Condition _condition(ValueId value) {
    if (_allocation.comparisons[value] case final comparison?) {
      return _compare(comparison);
    }
    _words.add(compareImmediate(_read(value, _left), 0));
    return .ne;
  }

  _Move _moveOf(ValueId value, Location to) => (
    from: _allocation.locations[value],
    bits: _allocation.constants[value],
    to: to,
  );

  List<_Move> _edgeMoves(Edge edge) {
    final parameters = _parameters[edge.block]!;
    return [
      for (final (i, argument) in edge.arguments.indexed)
        if (_allocation.locations[parameters[i]] case final to?)
          _moveOf(argument, to),
    ];
  }

  void _transfer(Transfer end, BlockId? next) {
    switch (end) {
      case Return(:final value):
        if (_allocation.tailCalls.contains(value)) return;
        _moveAll([
          _moveOf(value, .inRegister(resultRegister(function.signature))),
        ]);
        _restoreFrame();
        _words.add(returnToLink);
      case Jump(:final edge):
        _moveAll(_edgeMoves(edge));
        if (edge.block != next) _jump(edge.block.index);
      case Branch(:final condition, :final yes, :final no):
        _branch(condition, yes, no, next);
    }
  }

  void _branch(ValueId condition, Edge yes, Edge no, BlockId? next) {
    final yesMoves = _edgeMoves(yes), noMoves = _edgeMoves(no);
    final holds = _allocation.comparisons.containsKey(condition)
        ? _condition(condition)
        : null;
    final tested = holds == null ? _read(condition, _left) : 0;
    int branchOn(bool expected, int distance) => holds == null
        ? branchIfZero(tested, distance, ifNonzero: expected)
        : branchIf(expected ? holds : holds.inverse, distance);
    void jumpIf(bool expected, Object label) {
      if (far) {
        _words.add(branchOn(!expected, 2));
        _jump(label);
      } else {
        _fixup(label, 19, (distance) => branchOn(expected, distance));
      }
    }

    if (yesMoves.isEmpty && noMoves.isEmpty && yes.block == next) {
      jumpIf(false, no.block.index);
      return;
    }
    final trampoline = yesMoves.isEmpty ? null : Object();
    jumpIf(true, trampoline ?? yes.block.index);
    _moveAll(noMoves);
    if (no.block != next || trampoline != null) _jump(no.block.index);
    if (trampoline == null) return;
    _labels[trampoline] = _words.length;
    _moveAll(yesMoves);
    if (yes.block != next) _jump(yes.block.index);
  }

  void _jump(Object label) => _fixup(label, 26, branch);

  /// Leaves a word for a branch to [label], whose distance is signed [bits].
  void _fixup(Object label, int bits, int Function(int) encode) {
    _fixups.add((_words.length, label, bits, encode));
    _words.add(0);
  }

  /// Performs [moves] as if at once. A cycle goes through [_left], and a move
  /// between slots through [_right]. Constants are made last.
  ///
  /// formal/lean/Dartc/Aarch64/ParallelMoves.lean proves this order.
  void _moveAll(List<_Move> moves) {
    final pending = [
      for (final move in moves)
        if (move.from case final from? when from != move.to) (from, move.to),
    ];
    while (pending.isNotEmpty) {
      final ready = pending.indexWhere(
        (move) => !pending.any((other) => other.$1 == move.$2),
      );
      if (ready >= 0) {
        final (from, to) = pending.removeAt(ready);
        _place(from, to);
        continue;
      }
      final (from, _) = pending.first;
      const temporary = Location.inRegister(_left);
      _place(from, temporary);
      for (final (i, (source, to)) in pending.indexed) {
        if (source == from) pending[i] = (temporary, to);
      }
    }
    for (final (:from, :bits, :to) in moves) {
      if (from != null || bits == null) continue;
      final register = to.isRegister ? to.register : _left;
      _constant(register, bits);
      if (!to.isRegister) _words.add(store(register, sp, _slot(to)));
    }
  }

  void _place(Location from, Location to) {
    switch ((from.isRegister, to.isRegister)) {
      case (true, true):
        _words.add(move(to.register, from.register));
      case (true, false):
        _words.add(store(from.register, sp, _slot(to)));
      case (false, true):
        _words.add(load(to.register, sp, _slot(from)));
      case (false, false):
        _words
          ..add(load(_right, sp, _slot(from)))
          ..add(store(_right, sp, _slot(to)));
    }
  }
}
