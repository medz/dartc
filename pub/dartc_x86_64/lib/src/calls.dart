part of '../dartc_x86_64.dart';

/// The words that [x64Throw] saves, in descending order in every frame.
const x64Bank = (words: 5, step: -8);

/// Throws the value in RDI. [search] receives it with the preserved registers
/// and this frame's record. It returns the address of the handler and leaves
/// what the handler's frame holds in the registers' place.
Fragment x64Throw(String symbol, {required String search}) {
  final a = X64Assembler();
  Memory word(int i) => Memory(_sp, offset: 8 * i);
  a
    ..push(_fp)
    ..mov(_fp, _sp)
    ..binaryImmediate(.sub, _sp, 64);
  for (final (i, r) in preservedWords.indexed) {
    a.store(r, word(i));
  }
  a
    ..mov(_words[1], _sp)
    ..mov(_words[2], _fp)
    ..call(search);
  for (final (i, r) in [...preservedWords, _fp, _sp].indexed) {
    a.load(r, word(i));
  }
  a.jumpRegister(_ax);
  return Fragment.assembled(symbol, a.finish().text);
}

// The link of the suspended frames leads to the second word of a record.
const _link = 11, _notedAt = noted - 1;

/// [enterC], which leaves no frame, so that C returns to the program.
/// [suspended] is where an isolate has the link, if there are several.
Fragment x64EnterC(String symbol, {required int? suspended}) {
  final a = X64Assembler().._loadLink(suspended);
  for (final (i, r) in [...preservedWords, _fp, _sp].indexed) {
    a.store(r, _word(i));
  }
  a
    ..load(10, Memory(_sp))
    ..store(10, _word(preservedWords.length + 2))
    ..load(10, _word(-1))
    ..jumpRegister(10);
  return Fragment.assembled(symbol, a.finish().text);
}

/// [returnFromC].
Fragment x64ReturnFromC(String symbol, {required int? suspended}) {
  final a = X64Assembler().._loadLink(suspended);
  for (final (i, r) in [...preservedWords, _fp, _sp].indexed) {
    a.load(r, _word(i));
  }
  a
    ..load(10, _word(preservedWords.length + 2))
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
  void _loadLink(int? suspended) => load(
    _link,
    suspended == null
        ? Memory.relative(suspendedFrames)
        : Memory(_isolate, offset: suspended),
  );

  /// LOCK CMPXCHG writes RDX to the word at RDI if that is RSI, and gives the
  /// old word in RAX.
  void _exchangeWord() {
    mov(_ax, _words[1]);
    _byte(0xf0);
    _memory(0x0fb1, _words[2], Memory(_words[0]));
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
      _frame.safepoint(a.offset, live, [
        for (final at in traced) 8 * alloc.saved.length + localBytes - at,
      ]);
    }
    _moveAll(alloc.resultMoves(id, signature));
    _moveAll(alloc.unshelve(id));
  }

  void _indirectCall(ValueId id, CallAddress site) {
    final signature = site.abi ?? const CallSignature();
    final (:target, :moves) = alloc.indirectMoves(site, _ax);
    _moveAll(alloc.shelve(id));
    _moveAll(moves);
    var callee = target;
    if (site.variadic) {
      // A variadic function finds how many floating registers it got in AL.
      if (callee == _ax) a.mov(callee = _other, _ax);
      a.constant(_ax, signature.doubles.length);
    }
    a.callRegister(callee);
    _called(id, signature);
  }
}
