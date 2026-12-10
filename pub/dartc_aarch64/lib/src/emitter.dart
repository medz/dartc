import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_object/dartc_object.dart';

import 'allocation.dart';
import 'encoding.dart';
import 'moves.dart';

part 'pairs.dart';

/// Scratch registers, which hold a value only within one operation or move.
const _left = left, _right = right, _doubleScratch = d0 + 31;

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
  final _safepoints = <Safepoint>[];

  /// The code, or null where a conditional branch does not reach its target
  /// and the function needs to be [far].
  Fragment? emit() {
    final blocks = function.blocks;
    for (final (i, block) in blocks.indexed) {
      _lastAdd = null;
      _labels[block.id.index] = _words.length;
      if (i == 0) _enter();
      final definitions = block.definitions;
      for (var d = 0; d < definitions.length; d++) {
        final (id, operation) = definitions[d];
        if (d + 1 < definitions.length &&
            _paired(definitions[d], definitions[d + 1])) {
          d++;
        } else {
          _operation(id, operation);
        }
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
    return Fragment(
      symbol,
      code.buffer.asUint8List(),
      _calls,
      _addresses,
      _safepoints,
    );
  }

  /// The saved registers by their word in the frame, two of one kind at a
  /// time.
  late final _savedGroups = () {
    final saved = _allocation.saved, groups = <(int, int, int?)>[];
    for (var i = 0; i < saved.length; i++) {
      final paired =
          i + 1 < saved.length && (saved[i] < d0) == (saved[i + 1] < d0);
      groups.add((i, saved[i], paired ? saved[++i] : null));
    }
    return groups;
  }();

  /// A frame whose record a pair store reaches from sp. Its first saved
  /// registers move sp as they are stored where the access reaches.
  late final _smallFrame = _extra > 0 && _extra <= 504;
  late final _folded = switch (_savedGroups.firstOrNull) {
    (_, _, null) => _extra + 16 <= 256,
    (_, _, _) => _extra + 16 <= 512,
    null => false,
  };

  /// Stores or loads [group]; where [moving], sp moves by [bytes] before a
  /// store or after a load.
  int _access(
    (int, int, int?) group, {
    required bool load,
    bool moving = false,
    int bytes = 0,
  }) {
    final (word, first, second) = group;
    if (second != null) {
      final Writeback writeback = !moving
          ? .none
          : load
          ? .after
          : .before;
      final index = moving ? bytes ~/ 8 : word;
      return pair(first, second, sp, index, load: load, writeback: writeback);
    }
    if (!moving) return (load ? loadWord : store)(first, sp, word);
    return indexed(first, sp, bytes, load: load, before: !load);
  }

  /// A small frame takes its space as it saves the first registers, then
  /// stores the frame record above them; a larger one touches its pages in
  /// order so that it meets the guard page.
  void _enter() {
    if (_smallFrame) {
      final frameBytes = _extra + 16;
      _words.add(
        _folded
            ? _access(
                _savedGroups.first,
                load: false,
                moving: true,
                bytes: -frameBytes,
              )
            : subImmediate(sp, sp, frameBytes),
      );
      _words
        ..add(pair(frame, link, sp, _extra ~/ 8, load: false))
        ..add(addImmediate(frame, sp, _extra));
      for (final group in _savedGroups.skip(_folded ? 1 : 0)) {
        _words.add(_access(group, load: false));
      }
    } else if (_framed) {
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
    if (_smallFrame) {
      _words.add(pair(frame, link, sp, _extra ~/ 8, load: true));
      for (final group in _savedGroups.skip(_folded ? 1 : 0)) {
        _words.add(_access(group, load: true));
      }
      _words.add(
        _folded
            ? _access(
                _savedGroups.first,
                load: true,
                moving: true,
                bytes: _extra + 16,
              )
            : addImmediate(sp, sp, _extra + 16),
      );
    } else if (_framed) {
      for (final (i, register) in _allocation.saved.indexed) {
        _words.add(loadWord(register, sp, i));
      }
      _words
        ..add(addImmediate(sp, frame, 0))
        ..add(popFrame);
    }
  }

  int _slot(Location at) => _allocation.saved.length + at.slot;

  /// Records where the call that just ended keeps its references.
  void _safepoint(ValueId call) {
    if (_allocation.safepoints[call] case final slots?) {
      _safepoints.add((
        offset: _words.length * 4,
        slots: [for (final slot in slots) _extra - 8 * _slot(.inSlot(slot))],
      ));
    }
  }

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
      _words.add(loadWord(scratch, sp, _slot(at)));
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
      case SignedLessI64() || EqualI64():
        final d = _target(id);
        _words.add(setIf(d, _compare(operation)));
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
        _safepoint(id);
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
        _words.add(storeSized(_stored(value), base, width.bytes, scaled));
        return;
      case CallAddress(:final address, :final arguments):
        // x8 holds the target through parallel argument moves.
        final target = _read(address, 8);
        if (target != 8) _words.add(move(8, target));
        _moveAll([
          for (final (i, a) in arguments.indexed) _moveOf(a, .inRegister(i)),
        ]);
        _words.add(callRegister(8));
        _safepoint(id);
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
      case LoadReference(:final address, :final offset):
        final (base, scaled) = _memory(address, offset, .word);
        _words.add(loadSized(d, base, 8, scaled));
      case FrameAddress():
        _words.add(addImmediate(d, frame, 0));
      case SubI64(:final left, :final right):
        _words.add(switch (_small(right)) {
          final bits? => subImmediate(d, _read(left, _left), bits),
          null => subRegisters(d, _read(left, _left), _read(right, _right)),
        });
      case MulI64(:final left, :final right):
        _words.add(switch ((_power(left), _power(right))) {
          (_, final shift?) => shiftLeft(d, _read(left, _left), shift),
          (final shift?, _) => shiftLeft(d, _read(right, _left), shift),
          _ => multiply(d, _read(left, _left), _read(right, _right)),
        });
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

  /// The exponent of a constant that is a power of two.
  int? _power(ValueId value) => switch (_allocation.constants[value]) {
    final bits? when bits > 0 && bits & (bits - 1) == 0 => bits.bitLength - 1,
    _ => null,
  };

  /// Compares the operands of [comparison] and gives the condition that holds
  /// where it is true.
  Condition _compare(WordOp comparison) => switch (comparison) {
    SignedLessI64() => _compareLess(comparison),
    EqualI64(:final left, :final right) => _compareEqual(left, right),
    _ => throw StateError('Unexpected comparison $comparison'),
  };

  Condition _compareEqual(ValueId left, ValueId right) {
    final (value, constant) = _allocation.constants.containsKey(right)
        ? (left, _allocation.constants[right])
        : (right, _allocation.constants[left]);
    switch (constant) {
      case final bits? when bits >= 0 && bits < 4096:
        _words.add(compareImmediate(_read(value, _left), bits));
      case final bits? when bits < 0 && bits > -4096:
        _words.add(compareNegated(_read(value, _left), -bits));
      default:
        _words.add(compareRegisters(_read(left, _left), _read(right, _right)));
    }
    return .eq;
  }

  Condition _compareLess(SignedLessI64 comparison) {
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

  Move _moveOf(ValueId value, Location to) => (
    from: _allocation.locations[value],
    bits: _allocation.constants[value],
    to: to,
  );

  /// The moves an edge needs: a value already where its parameter lives
  /// needs none, which lets the branch fall through to that block.
  List<Move> _edgeMoves(Edge edge) {
    final parameters = _parameters[edge.block]!;
    return [
      for (final (i, argument) in edge.arguments.indexed)
        if (_allocation.locations[parameters[i]] case final to?)
          if (_moveOf(argument, to) case final move when move.from != to) move,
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

  /// What an equality with zero fused into a branch tests.
  ValueId? _zeroTested(ValueId condition) {
    final constants = _allocation.constants;
    return switch (_allocation.comparisons[condition]) {
      EqualI64(:final left, :final right) when constants[right] == 0 => left,
      EqualI64(:final left, :final right) when constants[left] == 0 => right,
      _ => null,
    };
  }

  /// A comparison with zero branches on the register, as does a condition
  /// that is not a comparison; any other comparison sets the flags.
  void _branch(ValueId condition, Edge yes, Edge no, BlockId? next) {
    final yesMoves = _edgeMoves(yes), noMoves = _edgeMoves(no);
    final zero = _zeroTested(condition);
    final holds = zero == null && _allocation.comparisons.containsKey(condition)
        ? _condition(condition)
        : null;
    final tested = holds == null ? _read(zero ?? condition, _left) : 0;
    int branchOn(bool expected, int distance) => holds == null
        ? branchIfZero(tested, distance, ifNonzero: expected != (zero != null))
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

  /// Performs [moves] as if at once.
  void _moveAll(List<Move> moves) {
    for (final (:from, :bits, :to) in sequenceMoves(moves)) {
      switch ((from, to.isRegister)) {
        case (null, _):
          _constant(to.register, bits!);
        case (final from?, true) when from.isRegister:
          _words.add(move(to.register, from.register));
        case (final from?, true):
          _words.add(loadWord(to.register, sp, _slot(from)));
        case (final from?, false):
          _words.add(store(from.register, sp, _slot(to)));
      }
    }
  }
}
