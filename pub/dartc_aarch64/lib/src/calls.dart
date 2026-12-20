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
    _calls.add(CallSite(_words.length * 4, symbolOf(target)));
    _words.add(tail ? branch(0) : call(0));
    _flags = null;
    _safepoint(id);
    if (!tail) _write(id, resultRegister(signature));
  }

  void _indirectCall(ValueId id, CallAddress site) {
    final signature = site.abi ?? const CallSignature();
    // x8 carries the address of an indirect result. x17 is free
    // throughout moves into registers (cycles go through x16).
    final target = signature.usesResultArea ? _right : 8;
    _moveAll([
      _allocation.moveOf(site.address, .inRegister(target)),
      for (final (value, r) in argumentRegisters(site.arguments, signature))
        _allocation.moveOf(value, .inRegister(r)),
    ]);
    _words.add(callRegister(target));
    _flags = null;
    _safepoint(id);
    if (site.destination case final area?) {
      _relative(_right, sp, _bufferBase + _allocation.buffers[area]!);
      for (final (i, r) in _allocation.registers.results(signature).indexed) {
        if (signature.resultStride == 4) {
          _words
            ..add(move(_left, r))
            ..add(storeSized(_left, _right, 4, i));
        } else {
          _words.add(store(r, _right, i));
        }
      }
    } else {
      _write(id, resultRegister(signature));
    }
  }
}
