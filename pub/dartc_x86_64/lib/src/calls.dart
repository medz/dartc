part of '../dartc_x86_64.dart';

/// Throws the value in the first argument register where the program saves the
/// registers of the bank that are in [saved]. [search] receives the value with
/// their place, the address after the call and the frame record there. It
/// returns the address of the handler with its frame record and its stack, and
/// leaves what its frame holds in the registers' place.
Fragment x64Throw(
  String symbol, {
  required String search,
  required int saved,
  X64Abi abi = .systemV,
}) {
  final a = X64Assembler(abi: abi);
  final home = 8 * (abi._homeWords ?? 0);
  final bytes = (home + 8 * abi.bank.words + 15) & -16;
  final [_, bank, returned, caller, ...] = abi.words;
  final [handler, frame, stack, ...] = abi.registers.wordResults;
  a.mov(caller, _fp);
  final steps = [a._pushed(_fp)];
  a.mov(_fp, _sp);
  steps.add(a._reserved(bytes));
  a._bank(_sp, home, load: false, saved: saved);
  if (home == 0) {
    a.mov(bank, _sp);
  } else {
    a.lea(bank, Memory(_sp, offset: home));
  }
  a
    ..load(returned, const Memory(_fp, offset: 8))
    ..call(search)
    .._bank(_sp, home, load: true, saved: saved)
    ..mov(_fp, frame)
    ..mov(_sp, stack)
    ..jumpRegister(handler);
  final text = a.finish().text;
  return Fragment.assembled(symbol, text, frames: abi._framesOf(text, steps));
}

// The link of the suspended frames leads to the second word of a record.
const _link = 11, _notedAt = noted - 1;

/// [enterC], which leaves no frame, so that C returns to the program.
/// [suspended] is where an isolate has the link, if there are several.
Fragment x64EnterC(
  String symbol, {
  required int? suspended,
  X64Abi abi = .systemV,
}) {
  final words = abi.bank.words;
  final a = X64Assembler(abi: abi)
    .._loadLink(suspended)
    .._bank(_link, 8 * _notedAt, load: false)
    ..store(_fp, _word(words))
    ..store(_sp, _word(words + 1))
    ..load(10, const Memory(_sp))
    ..store(10, _word(words + 2))
    ..load(10, _word(-1))
    ..jumpRegister(10);
  return Fragment.assembled(symbol, a.finish().text);
}

/// [returnFromC].
Fragment x64ReturnFromC(
  String symbol, {
  required int? suspended,
  X64Abi abi = .systemV,
}) {
  final words = abi.bank.words;
  final a = X64Assembler(abi: abi)
    .._loadLink(suspended)
    .._bank(_link, 8 * _notedAt, load: true)
    ..load(_fp, _word(words))
    ..load(_sp, _word(words + 1))
    ..load(10, _word(words + 2))
    ..binaryImmediate(.add, _sp, 8)
    ..constant(_ax, 0)
    ..jumpRegister(10);
  return Fragment.assembled(symbol, a.finish().text);
}

Memory _word(int i) => Memory(_link, offset: 8 * (_notedAt + i));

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

  void _loadLink(int? suspended) => load(
    _link,
    suspended == null
        ? Memory.relative(suspendedFrames)
        : Memory(_isolate, offset: suspended),
  );

  /// Moves what a function has to keep to or from the bank at [offset] from
  /// [base]: the words in [saved], or all.
  void _bank(int base, int offset, {required bool load, int saved = -1}) {
    Memory word(int i) => Memory(base, offset: offset + 8 * i);
    final vectors = abi._preservedDoubles;
    for (final (i, r) in vectors.indexed) {
      if (saved >> 2 * i & 1 == 0) continue;
      // Loading the low half clears the high one.
      final x = r - _xmm, low = word(2 * i + 1);
      load ? this.load(x, low, float: true) : store(x, low, float: true);
      _memory(load ? 0x660f16 : 0x660f17, x, word(2 * i), wide: false);
    }
    for (final (i, r) in abi.preserved.indexed) {
      final index = 2 * vectors.length + i;
      if (saved >> index & 1 == 0) continue;
      final at = word(index);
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
    if (alloc.edgeMoves(edge).isEmpty) return labels[edge.block]!;
    final label = CodeLabel();
    _landings.add((label, edge));
    return label;
  }

  void _called(ValueId id, CallSignature signature) {
    _returned = a.offset;
    if (alloc.safepoints[id] case final live?) {
      final traced = alloc.traced[id] ?? const <int>{};
      _frame.safepoint(a.offset, live, [for (final at in traced) bytes - at]);
    }
    _moveAll(alloc.resultMoves(id, signature));
    _moveAll(alloc.unshelve(id));
    if (!framed && id == alloc.framedCall) _leave();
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
    final (:target, :moves) = alloc.indirectMoves(site, _ax);
    if (!framed && id == alloc.framedCall) _enter();
    _moveAll(alloc.shelve(id));
    _moveAll(moves);
    var callee = target;
    if (site.variadic) {
      if (callee == _ax) a.mov(callee = _other, _ax);
      _nameFloats(signature);
    }
    a.callRegister(callee);
    _called(id, signature);
  }
}
