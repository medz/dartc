import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/allocation.dart';
import 'package:dartc_isa/moves.dart';
import 'package:dartc_object/dartc_object.dart';

import '../assembler.dart' show Arm64Assembler;
import 'allocation.dart';
import 'encoding.dart';

part 'branches.dart';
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
  final Set<String> pageStarts = const {},
  final Map<String, int> isolated = const {},
}) {
  late final _allocation = Allocation(
    function,
    isolated: isolated,
    pageStarts: isolated.isEmpty
        ? pageStarts
        : {...pageStarts, ...isolated.keys},
  );
  late final _framed =
      _allocation.calls ||
      _allocation.saved.isNotEmpty ||
      _allocation.slots > 0 ||
      _allocation.bufferBytes > 0;
  late final _bufferBase = 8 * (_allocation.saved.length + _allocation.slots);
  late final _extra = (_bufferBase + _allocation.bufferBytes + 15) & -16;
  late final _blocks = {for (final block in function.blocks) block.id: block};
  Map<Object, Object>? _passedCache;
  final _words = <int>[];
  (ValueId value, int word)? _lastAdd;
  final _labels = <Object, int>{};
  final _fixups = <(int, Object, int, int Function(int))>[];
  final _calls = <CallSite>[];
  final _addresses = <AddressSite>[];
  final _safepoints = <Safepoint>[];

  /// The registers parameters arrive in, read while the guard of an early
  /// return runs before the frame is built.
  Map<ValueId, int>? _incoming;

  /// Whether the block being emitted returns without a frame to restore.
  var _frameless = false;

  /// The frame's restore and return, which later returns branch to.
  Object? _epilogue;

  /// The comparison the flags hold, and the condition that tests it. A call
  /// or a block start, which other code may reach, forgets it.
  ((Condition, ValueId, ValueId), Condition)? _flags;

  /// Where each page base's loads and stores are, to add the low bits to.
  late final _lows = {for (final base in _allocation.pageBases) base: <int>[]};

  /// The block that returns before the frame is built, once [emit] has run.
  BlockId? get earlyExit => _earlyExit;
  BlockId? _earlyExit;

  /// The bytes from SP that hold the saved registers and spill slots, which
  /// no callee is lent.
  int get savedBytes => _bufferBase;

  /// Where the frame record is, in bytes from SP once the frame is built.
  int get recordOffset => _extra;

  /// The word each block's code starts at, in the order of the function's
  /// blocks, once [emit] has run.
  List<int> get starts => [
    for (final block in function.blocks) _labels[block.id.index]!,
  ];

  /// The code, or null where a conditional branch does not reach its target
  /// and the function needs to be [far].
  Fragment? emit() {
    final early = _earlyReturn();
    _earlyExit = early?.exit;
    final blocks = _allocation.layout(earlyExit: early?.exit);
    for (final (i, block) in blocks.indexed) {
      _lastAdd = null;
      _flags = null;
      _labels[block.id.index] = _words.length;
      if (i == 0) {
        if (early != null) _guard(block.end as Branch, early.rest);
        _enter();
      }
      final definitions = block.definitions;
      for (var d = 0; d < definitions.length; d++) {
        final (id, operation) = definitions[d];
        if (_allocation.indexedUpdate(definitions, d) case final update?) {
          _update(update);
          d += 3;
        } else if (d + 1 < definitions.length &&
            _paired(definitions[d], definitions[d + 1])) {
          d++;
        } else {
          _operation(id, operation);
        }
      }
      _frameless = !_framed || block.id == early?.exit;
      _transfer(switch (early) {
        (:final rest, exit: _, value: _) when i == 0 => Jump(Edge(rest)),
        (:final exit, :final value, rest: _) when exit == block.id => Return(
          value,
        ),
        _ => block.end,
      }, blocks.elementAtOrNull(i + 1)?.id);
    }
    for (final (at, label, bits, encode) in _fixups) {
      final distance = _labels[label]! - at;
      if (distance.bitLength >= bits) {
        if (far) throw RangeError('A branch of $symbol reaches past 128 MiB.');
        return null;
      }
      _words[at] = encode(distance);
    }
    return Fragment(
      symbol,
      instructionBytes(_words),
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
    // The restore's post-index adds what the signed field holds: below 256
    // bytes for one register and 512 for a pair.
    (_, _, null) => _extra + 16 < 256,
    (_, _, _) => _extra + 16 < 512,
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

  late final _saved = {
    for (final (i, reg) in _allocation.saved.indexed)
      if (reg < d0)
        _allocation.registers.preserved.indexOf(reg): _extra - 8 * i,
  };

  void _safepoint(ValueId call) {
    if (_allocation.safepoints[call] case (:final slots, :final registers)) {
      _safepoints.add(
        Safepoint(
          _words.length * 4,
          [for (final slot in slots) _extra - 8 * _slot(.inSlot(slot))],
          registers: registers,
          saved: _saved,
        ),
      );
    }
  }

  void _constant(int register, int bits) {
    final word = register < d0 ? register : _left;
    final mask = bits.bitLength > 16 ? Arm64Assembler.maskOf(bits) : null;
    if (mask != null) {
      _words.add(moveMask(word, mask));
    } else {
      _words.addAll(materialize(word, bits));
    }
    if (word != register) _words.add(move(register, word));
  }

  /// The register that has [value], using [scratch] if it is not in one.
  int _read(ValueId value, int scratch) {
    if (_incoming?[value] case final register?) return register;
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

  AddImmediate? _immediate(ValueId value, {bool negated = false}) =>
      switch (_allocation.constants[value]) {
        final constant? => addImmediateOf(negated ? -constant : constant),
        null => null,
      };

  void _directCall(ValueId id, CallDirect site) {
    final CallDirect(:target, :arguments, :signature) = site;
    final tail = _allocation.tailCalls.contains(id);
    _moveAll([
      for (final (argument, register) in argumentRegisters(
        arguments,
        signature,
      ))
        _allocation.moveOf(argument, .inRegister(register)),
    ]);
    if (tail) _restoreFrame();
    _calls.add(CallSite(_words.length * 4, symbolOf(target)));
    _words.add(tail ? branch(0) : call(0));
    _flags = null;
    _safepoint(id);
    if (!tail) _write(id, resultRegister(signature));
  }

  void _indirectCall(ValueId id, CallAddress site) {
    final CallAddress(:address, :arguments) = site;
    // x8 holds the target through parallel argument moves.
    final target = _read(address, 8);
    if (target != 8) _words.add(move(8, target));
    _moveAll([
      for (final (i, a) in arguments.indexed)
        _allocation.moveOf(a, .inRegister(i)),
    ]);
    _words.add(callRegister(8));
    _flags = null;
    _safepoint(id);
    _write(id, 0);
  }

  void _operation(ValueId id, WordOp operation) {
    final isDead =
        _allocation.uses(id) == 0 &&
        operation is! CallDirect &&
        operation is! CallAddress &&
        operation is! StoreWord;
    if (isDead || operation is ConstI64) return;
    if (_allocation.comparisons.containsKey(id)) return;
    switch (operation) {
      case RetainReference():
        return;
      case CopyI64(:final value):
        _write(id, _read(value, _target(id)));
      case SignedI64ToF64(:final value):
        final d = _target(id);
        _words.add(signedToDouble(d, _read(value, _left)));
        _write(id, d);
      case SqrtF64(:final value):
        final d = _target(id);
        _words.add(sqrtDouble(d, _read(value, _doubleScratch)));
        _write(id, d);
      case AddI64(:final left, :final right):
        final d = _target(id);
        if (_immediate(right) case final immediate?) {
          _words.add(addConstant(d, _read(left, _left), immediate));
        } else if (_immediate(left) case final immediate?) {
          _words.add(addConstant(d, _read(right, _left), immediate));
        } else {
          _words.add(addRegisters(d, _read(left, _left), _read(right, _right)));
        }
        _lastAdd = (id, _words.length - 1);
        _write(id, d);
      case CompareI64():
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
      case StoreWord(:final address, :final value, :final width, :final offset):
        final (base, scaled) = _memory(address, offset, width);
        _emitAccess(
          address,
          storeSized(_stored(value), base, width.bytes, scaled),
        );
      case CallAddress():
        _indirectCall(id, operation);
      case CallDirect():
        _directCall(id, operation);
      case ConstI64():
        break;
      default:
        _nativeOperation(id, operation);
    }
  }

  void _relative(int d, int base, int offset) {
    if (offset >= 4096) {
      _words.add(addImmediate(d, base, offset >> 12, shifted: true));
    }
    if (offset < 4096 || offset & 4095 != 0) {
      _words.add(addImmediate(d, offset < 4096 ? base : d, offset & 4095));
    }
  }

  void _logic(Logic logic, int d, ValueId left, ValueId right) {
    final constants = _allocation.constants;
    final swap = constants.containsKey(left);
    final n = _read(swap ? right : left, _left);
    final other = swap ? left : right, c = constants[other];
    final mask = c == null ? null : Arm64Assembler.maskOf(c);
    _words.add(
      mask == null
          ? logic.registers(d, n, _read(other, _right))
          : logic.immediate(d, n, mask),
    );
  }

  void _nativeOperation(ValueId id, WordOp op) {
    final d = _target(id);
    switch (op) {
      case RotateRightI64(:final value, :final bits):
        _words.add(rotateRight(d, _read(value, _left), bits));
      case CountZerosI64(:final value, :final trailing):
        final src = _read(value, _left);
        if (trailing) _words.add(reverseBits(d, src));
        _words.add(leadingZeros(d, trailing ? d : src));
      case SignExtendI32(:final value):
        _words.add(signExtendWord32(d, _read(value, _left)));
      case ZeroExtendI32(:final value):
        _words.add(moveWord32(d, _read(value, _left)));
      case PopulationI64(:final value):
        _words.addAll(population(d, _read(value, _left), _doubleScratch));
      case StackSpace():
        _relative(d, sp, _bufferBase + _allocation.buffers[id]!);
      case DataAddress(:final symbol) when isolated.containsKey(symbol):
        if (isolated[symbol] != 0) _relative(d, 28, isolated[symbol]!);
      case DataAddress(:final symbol):
        final page = pageStarts.contains(symbol) ? const <int>[] : _lows[id];
        _addresses.add(AddressSite(_words.length * 4, symbol, page));
        _words.add(pageAddress(d));
        if (page == null) _words.add(addImmediate(d, d, 0));
      case LoadWord(:final address, :final width, :final offset):
        final (base, scaled) = _memory(address, offset, width);
        _emitAccess(address, loadSized(d, base, width.bytes, scaled));
      case LoadReference(:final address, :final offset):
        final (base, scaled) = _memory(address, offset, .word);
        _emitAccess(address, loadSized(d, base, 8, scaled));
      case FrameAddress():
        _words.add(addImmediate(d, frame, 0));
      case OrI64(:final left, :final right):
        _logic(.orr, d, left, right);
      case XorI64(:final left, :final right):
        _logic(.eor, d, left, right);
      case AndI64(:final left, :final right):
        _logic(.and, d, left, right);
      case ShiftLeftI64(:final left, :final right):
        _words.add(
          shiftLeftRegister(d, _read(left, _left), _read(right, _right)),
        );
      case SubI64(:final left, :final right):
        _words.add(switch (_immediate(right, negated: true)) {
          final immediate? => addConstant(d, _read(left, _left), immediate),
          null => subRegisters(d, _read(left, _left), _read(right, _right)),
        });
      case MulI64(:final left, :final right):
        _words.add(switch ((_power(left), _power(right))) {
          (_, final shift?) => shiftLeft(d, _read(left, _left), shift),
          (final shift?, _) => shiftLeft(d, _read(right, _left), shift),
          _ => multiply(d, _read(left, _left), _read(right, _right)),
        });
      case UnsignedDivideI64(:final left, :final right):
        _words.add(switch (_power(right)) {
          final shift? => shiftRight(d, _read(left, _left), shift),
          null => divideUnsigned(d, _read(left, _left), _read(right, _right)),
        });
      case SubProductI64(:final from, :final left, :final right):
        final x = _read(left, _left);
        final base = _read(from, 8);
        final factor = _allocation.constants[right] ?? 0;
        _words.add(switch (exponentOf(factor.abs())) {
          final shift? when factor < 0 => addRegisters(d, base, x, shift),
          final shift? => subRegisters(d, base, x, shift),
          null => subtractProduct(d, x, _read(right, _right), base),
        });
      default:
        throw StateError('Unexpected native operation $op');
    }
    _write(id, d);
  }

  /// Record the relocation after any instructions preparing the operands.
  void _emitAccess(ValueId address, int instruction) {
    _lows[address]?.add(_words.length * 4);
    _words.add(instruction);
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

  int? _power(ValueId value) => switch (_allocation.constants[value]) {
    final constant? => exponentOf(constant),
    null => null,
  };

  void _transfer(Transfer end, BlockId? next) {
    switch (end) {
      case Return(:final value):
        if (_allocation.tailCalls.contains(value)) return;
        _moveAll([
          _allocation.moveOf(
            value,
            .inRegister(resultRegister(function.signature)),
          ),
        ]);
        if (_frameless) {
          _words.add(returnToLink);
        } else if (_epilogue case final shared?) {
          _jump(shared);
        } else {
          _labels[_epilogue = Object()] = _words.length;
          _restoreFrame();
          _words.add(returnToLink);
        }
      case Jump(:final edge):
        _moveAll(_allocation.edgeMoves(edge));
        if (edge.block != next) _jump(edge.block.index);
      case Branch(:final condition, :final yes, :final no):
        _branch(condition, yes, no, next);
    }
  }

  void _jump(Object label) => _fixup(label, 26, branch);

  /// Leaves a word for a branch to [label], whose distance is signed [bits].
  void _fixup(Object label, int bits, int Function(int) encode) {
    _fixups.add((_words.length, _passed[label] ?? label, bits, encode));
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
