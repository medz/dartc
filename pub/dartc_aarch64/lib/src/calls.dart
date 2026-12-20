part of 'emitter.dart';

extension on FunctionEmitter {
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
    if (lse && (target == compareExchangeWord || target == exchangeWord)) {
      _words.addAll(
        target == exchangeWord
            ? exchange(lse: true)
            : compareExchange(lse: true),
      );
      if (tail) _words.add(returnToLink);
    } else {
      _calls.add(CallSite(_words.length * 4, symbolOf(target)));
      _words.add(tail ? branch(0) : call(0));
    }
    _flags = null;
    _safepoint(id);
    if (!tail) _write(id, resultRegister(signature));
  }

  void _indirectCall(ValueId id, CallAddress site) {
    final signature = site.abi ?? const CallSignature();
    // x8 carries the address of an indirect result. x17 is free
    // throughout moves into registers (cycles go through x16).
    final (:target, :moves) = _allocation.indirectMoves(
      site,
      signature.usesResultArea ? _right : 8,
    );
    _moveAll(moves);
    _words.add(callRegister(target));
    _flags = null;
    _safepoint(id);
    if (site.destination case final area?) {
      _storeResult(signature, _bufferBase + _allocation.buffers[area]!);
    } else {
      _write(id, resultRegister(signature));
    }
  }

  void _storeResult(CallSignature signature, int offset) {
    final regs = _allocation.registers.results(signature);
    final width = signature.resultStride == 4
        ? AccessWidth.word32
        : AccessWidth.word;
    var base = sp;
    if (!Allocation.fitsOffset(
      offset + (regs.length - 1) * width.bytes,
      width,
    )) {
      _relative(_right, sp, offset);
      base = _right;
      offset = 0;
    }
    // AAPCS64 aggregate results occupy a single bank.
    for (var i = 0; i < regs.length; i++) {
      final index = offset ~/ width.bytes + i;
      if (width == .word && index < 64 && i + 1 < regs.length) {
        _words.add(pair(regs[i], regs[i + 1], base, index, load: false));
        i++;
      } else {
        _words.add(storeSized(regs[i], base, width.bytes, index));
      }
    }
  }
}
