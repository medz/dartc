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
part 'calls.dart';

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
  final bool lse = false,
  final bool frameRoots = false,
  final Set<String> pageStarts = const {},
  final Map<String, int> isolated = const {},
}) {
  late final _allocation = Allocation(
    function,
    isolated: isolated,
    frameRoots: frameRoots,
    pageStarts: isolated.isEmpty
        ? pageStarts
        : {...pageStarts, ...isolated.keys},
  );
  late final _framed = _allocation.needsFrame;
  late final _bufferBase = 8 * (_allocation.saved.length + _allocation.slots);
  late final _outgoing = _allocation.outgoingBytes;
  late final _extra =
      (_bufferBase + _allocation.bufferBytes - _outgoing + 15) & -16;
  late final _blocks = {for (final block in function.blocks) block.id: block};
  Map<Object, Object>? _passedCache;
  late final _entries = _branchEntries();
  final _words = <int>[];
  (ValueId value, int word, int Function(int) setFlags)? _flagSource;

  /// The value whose low half needs only the low halves of its operands, and
  /// the word that makes it.
  (ValueId value, int word)? _lowSource;

  /// The value that holds one bit of another, the word that selects it, the
  /// register and the bit.
  (ValueId value, int word, int register, int bit)? _bitSource;
  final _labels = <Object, int>{};
  final _fixups = <(int, Object, int, int Function(int))>[];
  final _calls = <CallSite>[];
  final _addresses = <AddressSite>[];
  final _safepoints = <Safepoint>[];

  /// The return address of each caught call, with the label and the moves of
  /// its handler, and the last return address.
  final _handlers = <(int, Edge)>[];
  var _returned = 0;

  /// The registers parameters arrive in, read while the guard of an early
  /// return runs before the frame is built.
  Map<ValueId, Location>? _incoming;

  /// Whether the block being emitted returns without a frame to restore.
  var _frameless = false;

  /// The frame's restore and return, which later returns branch to.
  Object? _epilogue;

  /// The comparison the flags hold, and the condition that tests it. A call
  /// or a block start, which other code may reach, forgets it.
  ((Condition, ValueId, ValueId), Condition)? _flags;

  /// Where each page base's loads and stores are, to add the low bits to.
  late final _lows = {for (final base in _allocation.pageBases) base: <int>[]};

  /// Where the frame record is, in bytes from SP once the frame is built.
  int get recordOffset => _extra + _outgoing;

  /// The code, or null where a conditional branch does not reach its target
  /// and the function needs to be [far].
  Fragment? emit() {
    final early = _earlyReturn();
    final blocks = _allocation.layout(earlyExit: early?.exit);
    for (final (i, block) in blocks.indexed) {
      _flagSource = null;
      _flags = null;
      _labels[block.id.index] = _words.length;
      _moveAll(_arrivals(block.id));
      if (i == 0) {
        if (early != null) _guard(block.end as Branch, early.rest);
        _enter();
      }
      final definitions = block.definitions;
      for (var d = 0; d < definitions.length; d++) {
        final (id, operation) = definitions[d];
        final consumed = _combine(definitions, d);
        if (consumed == 0) {
          _operation(id, operation);
        } else {
          d += consumed - 1;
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
    final handlers = [
      for (final (returned, edge) in _handlers)
        (returned: returned, handler: 4 * _landing(edge)),
    ];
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
      addresses: _addresses,
      safepoints: _safepoints,
      exit: _framed
          ? _allocation.frameExit(distance: _extra, frame: recordOffset)
          : null,
      handlers: handlers,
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
      _reserve(_extra);
      for (final group in _savedGroups) {
        _words.add(_access(group, load: false));
      }
    }
    _reserve(_outgoing);
    _moveAll(_allocation.entryMoves);
  }

  // Touch pages in order so a large frame meets the guard page.
  void _reserve(int bytes) {
    for (var left = bytes; left > 0; left -= 4096) {
      _words.add(
        left >= 4096
            ? subImmediate(sp, sp, 1, shifted: true)
            : subImmediate(sp, sp, left),
      );
      if (bytes > 4096) _words.add(store(zero, sp, 0));
    }
  }

  void _restoreFrame() {
    if (_outgoing != 0) _relative(sp, sp, _outgoing);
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
      for (final group in _savedGroups) {
        _words.add(_access(group, load: true));
      }
      if (_extra != 0) _words.add(addImmediate(sp, frame, 0));
      _words.add(popFrame);
    }
  }

  int _slot(int slot) => _outgoing ~/ 8 + _allocation.saved.length + slot;

  /// Loads or stores [register] at a place in memory. The return address is
  /// saved in the frame of a function with that many words, so its register
  /// forms the address.
  void _transferWord(int register, Location at, {required bool load}) {
    final (base, index) = switch (at.incomingWord) {
      final word? when _framed => (frame, word + 2),
      final word? => (sp, word),
      null => (sp, at.outgoingWord ?? _slot(at.slot!)),
    };
    final access = load ? loadWord : store;
    if (index < 4096) {
      _words.add(access(register, base, index));
    } else {
      _words
        ..add(addImmediate(link, base, index >> 9, shifted: true))
        ..add(access(register, link, index & 511));
    }
  }

  late final _frame = ManagedFrame(
    _safepoints,
    _allocation.registers.preserved,
    {
      for (final (i, reg) in _allocation.saved.indexed)
        if (reg < d0) reg: _extra - 8 * i,
    },
    (slot) => recordOffset - 8 * _slot(slot),
  );

  /// After each call.
  void _return(ValueId call) {
    _flags = null;
    _returned = _words.length * 4;
    if (_allocation.safepoints[call] case final live?) {
      _frame.safepoint(_words.length * 4, live);
    }
  }

  void _constant(int register, int bits) {
    if (register >= d0) {
      if (immediateDouble(register, bits) case final instruction?) {
        _words.add(instruction);
        return;
      }
    }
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
    if (_allocation.constants[value] case final bits?) {
      _constant(scratch, bits);
      return scratch;
    }
    final at = _incoming?[value] ?? _allocation.locations[value]!;
    if (at.isRegister) {
      if ((at.register < d0) == (scratch < d0)) return at.register;
      _words.add(move(scratch, at.register));
    } else {
      _transferWord(scratch, at, load: true);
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
      _transferWord(register, at, load: false);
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

  void _operation(ValueId id, WordOp operation) {
    if (!_allocation.needed(id, operation)) return;
    switch (operation) {
      case SpinHint():
        _words.add(0xd503203f); // YIELD
      case ReleaseWord(:final address, :final value):
        final base = _read(address, _left);
        _words.add(0xc89ffc00 | (base << 5) | _read(value, _right)); // STLR
      case RetainReference():
        return;
      case LoadAcquire32(:final address):
        final result = _allocation.uses(id) == 0 ? _left : _target(id);
        _words.add(loadAcquire32(result, _read(address, _left)));
        _write(id, result);
      case CopyI64(:final value):
        _write(id, _read(value, _target(id)));
      case SignedI64ToF64(:final value):
        final d = _target(id);
        _words.add(signedToDouble(d, _read(value, _left)));
        _write(id, d);
      case ConvertFloat(:final value, :final narrow):
        final d = _target(id);
        _words.add(
          convertFloat(d, _read(value, _doubleScratch), narrow: narrow),
        );
        _write(id, d);
      case SqrtF64(:final value):
        final d = _target(id);
        _words.add(sqrtDouble(d, _read(value, _doubleScratch)));
        _write(id, d);
      case ProductF64():
        _product(id, operation);
      case BinaryF64(:final operation, :final left, :final right):
        final d = _target(id);
        final n = _read(left, _doubleScratch);
        final m = _read(right, d0 + 30);
        _words.add(binaryDouble(operation, d, n, m));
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
        _flagSource = (id, _words.length - 1, settingAddFlags);
        _lowSource = (id, _words.length - 1);
        _write(id, d);
      case CompareI64():
        final d = _target(id);
        _words.add(setIf(d, _compare(operation)));
        _write(id, d);
      case SelectI64(:final condition, :final ifTrue, :final ifFalse):
        final holds = _condition(condition);
        final d = _target(id);
        final a = _wordRegister(ifTrue, _left), b = _wordRegister(ifFalse);
        _words.add(select(d, a, b, holds));
        _write(id, d);
      case StoreWord(:final address, :final value, :final width, :final offset):
        final (base, scaled) = _memory(address, offset, width);
        _emitAccess(
          address,
          storeSized(_wordRegister(value), base, width.bytes, scaled),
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

  void _product(ValueId id, ProductF64 op) {
    final d = _target(id);
    final n = _read(op.left, _doubleScratch);
    final m = _read(op.right, d0 + 30);
    final a = _read(op.term, d0 + 29);
    _words.add(productDouble(op.mode, d, n, m, a));
    _write(id, d);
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
      case ShiftRightI64(:final value, :final bits, :final signed):
        final n = _read(value, _left);
        _words.add(
          signed ? shiftRightSigned(d, n, bits) : shiftRight(d, n, bits),
        );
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
      case StackArguments(:final outgoing):
        final incoming = outgoing == 0 && _framed;
        _relative(d, incoming ? frame : sp, incoming ? 16 : 0);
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
      case LoadF64(:final address, :final offset):
      case LoadReference(:final address, :final offset):
        final (base, scaled) = _memory(address, offset, .word);
        _emitAccess(address, loadSized(d, base, 8, scaled));
      case FrameAddress():
        _words.add(addImmediate(d, frame, 0));
      case AcquireWord(:final address):
        _words.add(0xc8dffc00 | (_read(address, _left) << 5) | d); // LDAR
      case ThreadPointer():
        _words.add(0xd53bd040 | d); // MRS Xd, TPIDR_EL0
      case OrI64(:final left, :final right):
        _logic(.orr, d, left, right);
      case XorI64(:final left, :final right):
        _logic(.eor, d, left, right);
      case AndI64(:final left, :final right):
        _mask(id, d, left, right);
      case ShiftLeftI64(:final left, :final right):
        _shift(d, left, right);
      case SubI64(:final left, :final right):
        if (_subtract(d, left, right)) {
          _flagSource = (id, _words.length - 1, settingAddFlags);
          _lowSource = (id, _words.length - 1);
        }
      case MulI64():
        if (_multiply(d, op)) _lowSource = (id, _words.length - 1);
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
    final base = _read(address, _left);
    offset = _allocation.offsetOf(address, offset);
    if (Allocation.fitsOffset(offset, width)) {
      return (base, offset ~/ width.bytes);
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

  /// Performs [moves] as if at once.
  void _moveAll(List<Move> moves) {
    for (final (:from, :bits, :to) in sequenceMoves(moves)) {
      switch ((from, to.isRegister)) {
        case (null, _):
          _constant(to.register, bits!);
        case (final from?, true) when from.isRegister:
          _words.add(move(to.register, from.register));
        case (final from?, true):
          _transferWord(to.register, from, load: true);
        case (final from?, false):
          _transferWord(from.register, to, load: false);
      }
    }
  }
}
