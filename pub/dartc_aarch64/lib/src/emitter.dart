import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/allocation.dart';
import 'package:dartc_isa/dartc_isa.dart' show Copies;
import 'package:dartc_isa/moves.dart';
import 'package:dartc_object/dartc_object.dart';

import 'allocation.dart';
import 'encoding.dart';

part 'branches.dart';
part 'frames.dart';
part 'pairs.dart';
part 'calls.dart';
part 'lanes.dart';
part 'words.dart';
part 'copies.dart';

/// Scratch registers, which hold a value only within one operation or move.
const _left = left, _right = right, _doubleScratch = d0 + 31;

/// Whether a constant takes an instruction to make, since it is no immediate
/// operand. One beside a power of two is a shift and a sum.
bool needsRegister(int bits, {required bool floating}) => floating
    ? bits != 0
    : maskOf(bits) == null &&
          addImmediateOf(bits) == null &&
          exponentOf(bits - 1) == null &&
          exponentOf(bits + 1) == null;

/// Emits [function] as the code of [symbol], which follows the AArch64
/// procedure call standard. Calls are made to the symbols [symbolOf] gives.
///
/// Where [far], a conditional branch skips over a branch to its target, which
/// reaches 128 MiB instead of 1 MiB. The block [last] comes behind all others.
final class FunctionEmitter(
  final LirFunction function,
  final String symbol,
  final String Function(Declaration) symbolOf, {
  final BlockId? last,
  final bool far = false,
  final bool lse = false,
  final bool isWindows = false,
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

  /// Whether the function has its frame from the start to the end.
  late final _framed = _allocation.needsFrame && _allocation.framedCall == null;
  late final _bufferBase = 8 * (_allocation.saved.length + _allocation.slots);
  late final _outgoing = _allocation.outgoingBytes;
  late final _extra =
      (_bufferBase + _allocation.bufferBytes - _outgoing + 15) & -16;
  late final _blocks = _allocation.layout(last: last);
  late final _entries = _branchEntries();
  final _words = <int>[];
  final _copies = Copies();

  /// How many words [_copies] knows of.
  var _copied = 0;
  (ValueId value, int word, int Function(int) setFlags)? _flagSource;

  /// The value whose low half needs only the low halves of its operands, and
  /// the word that makes it.
  (ValueId value, int word)? _lowSource;

  /// The value that a word only shifts, the word, the register that it reads
  /// and how another instruction shifts that itself.
  (ValueId value, int word, int register, int form)? _shiftSource;

  /// The value that holds one bit of another, the word that selects it, the
  /// register and the bit.
  (ValueId value, int word, int register, int bit)? _bitSource;
  final _labels = <Object, int>{};

  /// The doubles behind the code, each with its label.
  final _doubles = <int, Object>{};
  final _fixups = <(int, Object, int, int Function(int))>[];
  final _calls = <CallSite>[];
  final _addresses = <AddressSite>[];
  final _safepoints = <Safepoint>[];

  /// What builds a frame, from where on, and all frames.
  var _steps = <FrameStep>[];
  var _enteredAt = 0;
  final _frames = <CodeFrame>[];

  /// The return address of each caught call, with the label and the moves of
  /// its handler, and the last return address.
  final _handlers = <(int, Edge)>[];
  var _returned = 0;

  /// The frame's restore and return, which later returns branch to.
  Object? _epilogue;

  /// What the flags tell, a comparison or a value that is zero or not, and the
  /// condition that holds where it is true. A call or a block start, which
  /// other code may reach, forgets it.
  var _flags = const <Object, Condition>{};

  /// Where each page base's loads and stores are, to add the low bits to.
  late final _lows = {for (final base in _allocation.pageBases) base: <int>[]};

  /// Where the frame record is, in bytes from SP once the frame is built.
  int get recordOffset => _extra + _outgoing;

  /// The code, or null where a conditional branch does not reach its target
  /// and the function needs to be [far].
  Fragment? emit() {
    for (final (i, block) in _blocks.indexed) {
      _flagSource = null;
      _bitSource = null;
      _shiftSource = null;
      _copies.forget();
      _flags = const {};
      _labels[block.id.index] = _words.length;
      _moveAll(_arrivals(block.id));
      if (i == 0) {
        if (_framed) _enter();
        _moveAll(_allocation.entryMoves);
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
      _transfer(block.end, _blocks.elementAtOrNull(i + 1)?.id);
    }
    final handlers = [
      for (final (returned, edge) in _handlers)
        (returned: returned, handler: 4 * _landing(edge)),
    ];
    if (_framed) _describeFrame();
    for (final MapEntry(key: bits, value: label) in _doubles.entries) {
      _labels[label] = _words.length;
      _words
        ..add(bits & 0xffffffff)
        ..add(bits >>> 32);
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
      addresses: _addresses,
      safepoints: _safepoints,
      exit: _allocation.needsFrame
          ? _allocation.frameExit(distance: _extra, frame: recordOffset)
          : null,
      handlers: handlers,
      frames: _frames,
    );
  }

  /// The saved registers by their word in the frame, two of one kind at a
  /// time.
  late final _savedGroups = () {
    final saved = _allocation.saved, groups = <(int, int, int?)>[];
    for (var i = 0; i < saved.length; i++) {
      final paired =
          i + 1 < saved.length &&
          (saved[i] < d0) == (saved[i + 1] < d0) &&
          // The tables of Windows tell a pair by its first register.
          (!isWindows || saved[i + 1] == saved[i] + 1);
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

  int _slot(int slot) => _outgoing ~/ 8 + _allocation.saved.length + slot;

  /// The register that a place in memory is above, and by how many words.
  (int, int) _wordOf(Location at) => switch (at.incomingWord) {
    final word? when _framed => (frame, word + 2),
    final word? => (sp, word),
    null => (sp, at.outgoingWord ?? _slot(at.slot!)),
  };

  /// Loads or stores [register] at a place in memory. The return address is
  /// saved in the frame of a function with that many words, so its register
  /// forms the address.
  void _transferWord(int register, Location at, {required bool load}) {
    final (base, index) = _wordOf(at);
    final access = load ? loadWord : store;
    if (index < 4096) {
      final word = access(register, base, index);
      if (at.slot == null || register >= d0) {
        _words.add(word);
      } else if (load) {
        _copy(register, -1 - index, word);
      } else {
        _copy(-1 - index, register, word);
      }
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
    _flags = const {};
    _returned = _words.length * 4;
    if (_allocation.safepoints[call] case final live?) {
      final traced = _allocation.traced[call] ?? const <int>{};
      _frame.safepoint(_words.length * 4, live, [
        for (final at in traced) recordOffset - _bufferBase - at,
      ]);
    }
  }

  /// How often the function reads each constant. From the second read on a
  /// double behind the code takes no more room than two instructions for each.
  late final _constantUses = () {
    final uses = <int, int>{};
    _allocation.constants.forEach((id, bits) {
      uses[bits] = (uses[bits] ?? 0) + _allocation.uses(id);
    });
    return uses;
  }();

  void _constant(int register, int bits) {
    if (register >= d0) {
      if (immediateDouble(register, bits) case final instruction?) {
        _words.add(instruction);
        return;
      }
    }
    final word = register < d0 ? register : _left;
    final mask = bits.bitLength > 16 ? maskOf(bits) : null;
    final made = mask != null
        ? [moveMask(word, mask)]
        : materialize(word, bits);
    if (word != register &&
        (made.length > 1 || _constantUses[bits]! > 1) &&
        !far) {
      final label = _doubles.putIfAbsent(bits, Object.new);
      _fixups.add((_words.length, label, 19, (n) => loadNear(register, n)));
      _words.add(0);
      return;
    }
    _words.addAll(made);
    if (word != register) _move(register, word);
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
      _move(scratch, at.register);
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
      _move(at.register, register);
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
      case ReleaseWord(:final address, :final value):
        final base = _read(address, _left);
        _words.add(0xc89ffc00 | (base << 5) | _read(value, _right)); // STLR
      case RetainReference():
        return;
      case LoadAcquire32(:final address):
        final result = _allocation.uses(id) == 0 ? _left : _target(id);
        _words.add(loadAcquire32(result, _read(address, _left)));
        _write(id, result);
      case SwapIsolate(:final value):
        final next = _read(value, _left);
        _words
          ..add(move(_right, 28))
          ..add(move(28, next));
        _write(id, _right);
      case CopyI64(:final value):
        _write(id, _read(value, _target(id)));
      case SignedI64ToF64() ||
          ConvertFloat() ||
          SqrtF64() ||
          RoundF64() ||
          F64ToSignedI64() ||
          ProductF64() ||
          BinaryF64():
        _floating(id, operation);
      case AddI64() || AndI64() when _allocation.doubles.contains(id):
        _floating(id, operation);
      case AddI64(:final left, :final right):
        final d = _target(id);
        if (_immediate(right) case final immediate?) {
          _words.add(addConstant(d, _read(left, _left), immediate));
        } else if (_immediate(left) case final immediate?) {
          _words.add(addConstant(d, _read(right, _left), immediate));
        } else {
          _words.add(_sum(d, left, right));
        }
        _flagSource = (id, _words.length - 1, settingAddFlags);
        _lowSource = (id, _words.length - 1);
        _write(id, d);
      case Comparison():
        final d = _target(id), holds = _compare(operation);
        _words.add(setIf(d, holds));
        _write(id, d);
        _flags = {..._flags, id: holds};
      case SelectI64(:final condition, :final ifTrue, :final ifFalse):
        final holds = _condition(condition);
        final d = _target(id);
        if (d < d0) {
          _words.add(_choice(d, ifTrue, ifFalse, holds));
        } else {
          final a = _read(ifTrue, _doubleScratch), b = _read(ifFalse, d0 + 30);
          _words.add(selectDouble(d, a, b, holds));
        }
        _write(id, d);
      case StoreWord(:final address, :final value, :final width, :final offset):
        final (base, place) = _memory(address, offset, width);
        _emitAccess(
          address,
          storeSized(_stored(value), base, width.bytes, 0) + place,
        );
      case CallAddress():
        _indirectCall(id, operation);
      case CallDirect():
        _directCall(id, operation);
      case StoreLanes():
        _storeLanes(operation);
      case LaneOp():
        _makeLanes(id, operation);
      case LaneWord(:final value, :final index):
        _takeLane(id, value, index);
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

  void _nativeOperation(ValueId id, WordOp op) {
    final d = _target(id);
    switch (op) {
      case RotateRightI64() ||
          ShiftRightI64() ||
          ShiftRightByI64() ||
          MultiplyHighI64() ||
          CountZerosI64() ||
          SwapBytesI64() ||
          SignExtendI32() ||
          ZeroExtendI32() ||
          PopulationI64():
        _bits(id, d, op);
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
        final (base, place) = _memory(address, offset, width);
        _emitAccess(address, loadSized(d, base, width.bytes, 0) + place);
      case LoadReference(:final address, :final offset):
        final (base, place) = _memory(address, offset, .word);
        _emitAccess(address, loadSized(d, base, 8, 0) + place);
      case FrameAddress():
        _words.add(addImmediate(d, frame, 0));
      case AcquireWord(:final address):
        _words.add(0xc8dffc00 | (_read(address, _left) << 5) | d); // LDAR
      case ThreadPointer():
        _words.add(
          isWindows
              ? move(d, 18) // The block of the thread
              : 0xd53bd040 | d, // MRS Xd, TPIDR_EL0
        );
      case OrI64(:final left, :final right):
        _logic(.orr, d, left, right);
      case XorI64(:final left, :final right):
        _logic(.eor, d, left, right);
      case AndI64(:final left, :final right):
        _mask(id, d, left, right);
      case ShiftLeftI64(:final left, :final right):
        _shift(id, d, left, right);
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
      case SignedDivideI64(:final left, :final right):
        _words.add(divideSigned(d, _read(left, _left), _read(right, _right)));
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

  /// A base register and what a displacement adds to the instruction: an
  /// unsigned scaled one of 12 bits, or a signed one of nine that has another
  /// form.
  (int, int) _memory(ValueId address, int offset, AccessWidth width) {
    final base = _read(address, _left);
    offset = _allocation.offsetOf(address, offset);
    if (Allocation.fitsOffset(offset, width)) {
      return (base, offset ~/ width.bytes << 10);
    }
    if (offset >= -256 && offset < 256) {
      return (base, ((offset & 511) << 12) - (1 << 24));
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
    final writes = sequenceMoves(moves);
    for (var i = 0; i < writes.length;) {
      final (:from, :bits, :to, :wide) = writes[i];
      if (wide) {
        _moveLanes(from!, to);
      } else if (from == null) {
        _constant(to.register, bits!);
      } else if (from.isRegister && to.isRegister) {
        _move(to.register, from.register);
      } else {
        final run = writes
            .skip(i)
            .takeWhile(
              (m) =>
                  !m.wide &&
                  m.from?.isRegister == from.isRegister &&
                  m.to.isRegister == to.isRegister,
            )
            .toList();
        _transferWords([
          for (final (:from, bits: _, :to, wide: _) in run)
            from!.isRegister ? (from.register, to) : (to.register, from),
        ], load: to.isRegister);
        i += run.length;
        continue;
      }
      i++;
    }
  }

  /// Loads or stores [registers] in any order, two at once where they are of
  /// one kind and their words are neighbours.
  void _transferWords(List<(int, Location)> registers, {required bool load}) {
    final sorted = [
      for (final (register, at) in registers) (register, at, _wordOf(at)),
    ]..sort((a, b) => a.$3.$2 - b.$3.$2);
    for (var i = 0; i < sorted.length; i++) {
      final (first, at, (base, index)) = sorted[i];
      if (sorted.elementAtOrNull(i + 1) case (final second, _, final next)
          when next == (base, index + 1) &&
              first < d0 == second < d0 &&
              index < 64) {
        _words.add(pair(first, second, base, index, load: load));
        i++;
      } else {
        _transferWord(first, at, load: load);
      }
    }
  }
}
