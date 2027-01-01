part of '../dartc_x86_64.dart';

/// Throws the value in the first argument register. [search] receives the
/// address after the call, the frame record there, [unwindEntries] and where the
/// code starts. It gives the address and the frame record of the handler, and
/// zero. Or it gives the place of the registers that a frame on the way saved,
/// that frame and which they are. They are loaded, and the search goes on from
/// the next frame. The program saves those of the bank that are in [saved].
Fragment x64Throw(
  String symbol, {
  required String search,
  required int saved,
  required String anchor,
  required int? caught,
  X64Abi abi = .systemV,
}) {
  final a = X64Assembler(abi: abi);
  final home = 8 * (abi._homeWords ?? 0);
  final [returned, caller, table, start, ...] = abi.words;
  final [at, record, bits, ...] = abi.registers.wordResults;
  const place = X64Assembler.r10, code = X64Assembler.r11;
  final far = CodeLabel(), again = CodeLabel(), leave = CodeLabel();
  a
    ..store(
      returned,
      caught == null
          ? const Memory.relative(caughtObject)
          : Memory(_isolate, offset: caught),
    )
    ..load(returned, const Memory(_sp))
    ..lea(place, Memory.relative(anchor))
    ..binary(.sub, place, returned)
    ..neg(place)
    ..loadWidth(.word32, code, const Memory.relative(unwindEntries))
    ..binary(.cmp, place, code)
    ..jumpIf(.above, far)
    ..load(place, Memory(returned))
    ..mov(code, place, narrow: true)
    ..binaryImmediate(.and, code, x64CatchMark.mask, narrow: true)
    ..binaryImmediate(.cmp, code, x64CatchMark.bits, narrow: true)
    ..jumpIf(.notEqual, far)
    ..shiftImmediate(.shl, place, x64CatchMark.left)
    ..shiftImmediate(.sar, place, x64CatchMark.right)
    ..lea(place, Memory(place, index: returned, offset: x64CatchMark.after))
    ..jumpRegister(place)
    ..bind(far)
    ..mov(caller, _fp);
  final steps = [a._pushed(_fp)];
  a.mov(_fp, _sp);
  if (home != 0) steps.add(a._reserved(home));
  a
    ..load(returned, const Memory(_fp, offset: 8))
    ..bind(again)
    ..lea(table, const Memory.relative(unwindEntries))
    ..lea(start, Memory.relative(anchor))
    ..call(search);
  if (saved != 0) {
    a
      ..test(bits, bits)
      ..jumpIf(.notEqual, leave);
  }
  a
    ..mov(_fp, record)
    ..jumpRegister(at);
  if (saved != 0) {
    a
      ..bind(leave)
      .._restore(bits, at, saved)
      ..load(returned, Memory(record, offset: 8))
      ..load(caller, Memory(record))
      ..jump(again);
  }
  final text = a.finish().text;
  return Fragment.assembled(symbol, text, frames: abi._framesOf(text, steps));
}

/// A NOP that names the handler as an operand in memory.
const CatchMark x64CatchMark = (
  mask: 0xffffff,
  bits: 0x051f0f,
  left: 8,
  right: 32,
  after: 7,
);

/// [throwOutward], which goes on as [thrower] would in the caller.
Fragment x64ThrowOutward(String symbol, {required String thrower}) {
  final a = X64Assembler()
    ..leave()
    ..tailCall(thrower);
  return Fragment.assembled(symbol, a.finish().text);
}

/// [enterC] with the record in R11. It leaves no frame, so that C returns to
/// the program. [suspended] is where an isolate has the link, if there are
/// several. [leaves] tells whether C can leave its functions.
Fragment x64EnterC(
  String symbol, {
  required int? suspended,
  required bool leaves,
  X64Abi abi = .systemV,
}) {
  final link = _linkAt(suspended);
  final a = X64Assembler(abi: abi)
    ..load(_tmp, link)
    ..store(_tmp, _word(0))
    ..lea(_tmp, _word(1))
    ..store(_tmp, link)
    ..store(_fp, _word(1))
    ..load(_tmp, const Memory(_sp))
    ..store(_tmp, _word(2));
  if (leaves) {
    a
      .._bank(_other, 8 * noted, load: false)
      ..store(_sp, _word(noted + abi.bankWords));
  }
  a
    ..load(_tmp, _word(noted - 1))
    ..jumpRegister(_tmp);
  return Fragment.assembled(symbol, a.finish().text);
}

/// [returnFromC].
Fragment x64ReturnFromC(
  String symbol, {
  required int? suspended,
  X64Abi abi = .systemV,
}) {
  final a = X64Assembler(abi: abi)
    ..load(_other, _linkAt(suspended))
    ..binaryImmediate(.sub, _other, 8)
    .._bank(_other, 8 * noted, load: true)
    ..load(_fp, _word(1))
    ..load(_sp, _word(noted + abi.bankWords))
    ..load(_tmp, _word(2))
    ..binaryImmediate(.add, _sp, 8)
    ..constant(_ax, 0)
    ..jumpRegister(_tmp);
  return Fragment.assembled(symbol, a.finish().text);
}

/// The word [i] of the record in R11.
Memory _word(int i) => Memory(_other, offset: 8 * i);

Memory _linkAt(int? suspended) => suspended == null
    ? Memory.relative(suspendedFrames)
    : Memory(_isolate, offset: suspended);

/// The [trampolines]: LEA and an indirect JMP for each.
Fragment x64Trampolines(String symbol) {
  final a = X64Assembler();
  for (var i = 0; i < trampolineCount; i++) {
    const step = trampolineDataBytes - trampolineBytes;
    // LEA RAX, [RIP + distance] and JMP [RAX].
    const [0x48, 0x8d, 0x05].forEach(a._byte);
    a._int32(trampolineDistance + step * i - 7);
    const [0xff, 0x20, 0xcc, 0xcc, 0xcc].forEach(a._byte);
  }
  return Fragment.assembled(symbol, a.finish().text);
}

extension on X64Assembler {
  FrameStep _pushed(int register) {
    push(register);
    return PushStep(offset, register);
  }

  FrameStep _reserved(int bytes) {
    binaryImmediate(.sub, _sp, bytes);
    return AllocateStep(offset, bytes);
  }

  /// Loads the registers of the bank in [bits] from [at] downwards. No frame
  /// has others than those in [saved].
  void _restore(int bits, int at, int saved) {
    final done = CodeLabel(), vectors = 2 * abi._preservedDoubles.length;
    final first = Memory(at);
    for (final (place, index) in restoreOrder(saved).indexed) {
      // The words of a vector are saved together.
      if (index < vectors && index.isOdd) continue;
      final skip = CodeLabel(), isVector = index < vectors;
      if (mayEndAt(place)) {
        binaryImmediate(.cmp, bits, 1 << index, narrow: true);
        jumpIf(.below, done);
      }
      _reg(0x0fba, 4, bits, wide: false);
      _byte(index);
      jumpIf(.aboveOrEqual, skip);
      if (isVector) {
        _halves(abi._bank[index], first, Memory(at, offset: -8), load: true);
      } else {
        load(abi._bank[index], first);
      }
      binaryImmediate(.sub, at, isVector ? 16 : 8);
      bind(skip);
    }
    bind(done);
  }

  void _halves(int r, Memory high, Memory low, {required bool load}) {
    // Loading the low half clears the high one.
    final x = r - _xmm;
    load ? this.load(x, low, float: true) : store(x, low, float: true);
    _memory(load ? 0x660f16 : 0x660f17, x, high, wide: false);
  }

  /// Moves what a function has to keep to or from the bank at [offset] from
  /// [base].
  void _bank(int base, int offset, {required bool load}) {
    Memory word(int i) => Memory(base, offset: offset + 8 * i);
    final vectors = abi._preservedDoubles;
    for (final (i, r) in vectors.indexed) {
      _halves(r, word(2 * i), word(2 * i + 1), load: load);
    }
    for (final (i, r) in abi.preserved.indexed) {
      final at = word(2 * vectors.length + i);
      load ? this.load(r, at) : store(r, at);
    }
  }

  /// LOCK CMPXCHG writes the third argument to the word at the first one if
  /// that is the second one, and gives the old word in RAX.
  void _exchangeWord() {
    final [address, expected, value, ...] = abi.words;
    mov(_ax, expected);
    _byte(0xf0);
    _memory(0x0fb1, value, Memory(address));
  }
}

extension on _Emitter {
  /// Where the handler of [edge] starts. Its moves follow the function.
  CodeLabel _landing(Edge edge) {
    if (alloc.caught.contains(edge.block) && alloc.edgeMoves(edge).isEmpty) {
      return labels[edge.block]!;
    }
    final label = CodeLabel();
    _landings.add((label, edge));
    return label;
  }

  /// A throw gives its handler the frame record alone.
  void _regainStack() => a.lea(_sp, Memory(_fp, offset: -bytes));

  void _called(ValueId id, CallSignature signature) {
    if (alloc.safepoints[id] case final live?) {
      final traced = alloc.traced[id] ?? const <int>{};
      _frame.safepoint(a.offset, live, [for (final at in traced) bytes - at]);
    }
    if (alloc.handlers[id] case final edge?) a.catchAt(_landing(edge));
    _moveAll(alloc.resultMoves(id, signature));
    _moveAll(alloc.unshelve(id));
    if (_hasOwnFrame(id)) _leave();
  }

  /// Tells a variadic function which registers have doubles: their number in
  /// AL, or on Windows by a copy in the word register of the same position.
  void _nameFloats(CallSignature signature) {
    if (abi == .systemV) return a.constant(_ax, signature.doubles.length);
    final first = signature.indirectResult ? 1 : 0;
    for (final i in signature.doubles) {
      if (first + i < abi.floats) {
        a.floatToBits(abi.words[first + i], first + i);
      }
    }
  }

  void _indirectCall(ValueId id, CallAddress site) {
    final signature = site.abi ?? const CallSignature();
    final (:target, :moves) = alloc.indirectMoves(id, site, _ax);
    if (_hasOwnFrame(id)) _enter();
    _moveAll(alloc.shelve(id));
    _moveAll(moves);
    if (alloc.tailCalls.contains(id)) {
      if (framed) _leave();
      return a.jumpRegister(target);
    }
    var callee = target;
    final through = site.through;
    if (through != null || site.variadic && callee == _ax) {
      a.mov(_other, callee);
      callee = _other;
    }
    if (site.variadic) _nameFloats(signature);
    through == null ? a.callRegister(callee) : a.call(symbolOf(through));
    a.called(site.line);
    _called(id, signature);
  }
}
