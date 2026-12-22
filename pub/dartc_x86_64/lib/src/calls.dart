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

extension on X64Assembler {
  /// LOCK XADD increments the counter and returns its old value in RAX.
  void _takeTicket(int base) {
    if (base == X64Assembler.rax) {
      mov(_tmp, base);
      base = _tmp;
    }
    constant(X64Assembler.rax, 1);
    _byte(0xf0);
    _memory(0x0fc1, X64Assembler.rax, Memory(base));
  }

  void _pause() {
    _byte(0xf3);
    _byte(0x90);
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
