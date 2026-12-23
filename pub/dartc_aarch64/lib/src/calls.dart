part of 'emitter.dart';

extension on FunctionEmitter {
  void _directCall(ValueId id, CallDirect site) {
    final CallDirect(:target, :arguments, :signature) = site;
    final stops = _allocation.stops.contains(id);
    final tail = _allocation.tailCalls.contains(id) || stops && !_framed;
    if (_allocation.framedCalls.contains(id)) _enterFor(id);
    _moveAll(_allocation.shelve(id));
    _moveAll(_allocation.argumentMoves(arguments, signature));
    if (tail && _framed) _restoreFrame();
    if (lse && target == compareExchange) {
      _words.addAll(exchangeWord(lse: true));
      if (tail) _words.add(returnToLink);
    } else {
      final outward =
          !tail && _allocation.throwsOutward(id, site) && _restoresAtOnce;
      if (outward) {
        for (final group in _savedGroups) {
          _words.add(_access(group, load: true));
        }
      }
      final entered = outward ? throwOutward : target;
      _calls.add(CallSite(_words.length * 4, symbolOf(entered)));
      _words.add(tail ? branch(0) : call(0));
    }
    if (tail) return;
    _return(id);
    _moveAll(_allocation.resultMoves(id, signature));
    _moveAll(_allocation.unshelve(id));
    if (_allocation.framedCalls.contains(id)) _leaveAfter(id);
  }

  void _indirectCall(ValueId id, CallAddress site) {
    final signature = site.abi ?? const CallSignature();
    // x8 carries the address of an indirect result. x17 is free
    // throughout moves into registers (cycles go through x16).
    final (:target, :moves) = _allocation.indirectMoves(
      site,
      signature.indirectResult ? _right : 8,
    );
    if (_allocation.framedCalls.contains(id)) _enterFor(id);
    _moveAll(_allocation.shelve(id));
    _moveAll(moves);
    _words.add(callRegister(target));
    _return(id);
    _moveAll(_allocation.resultMoves(id, signature));
    _moveAll(_allocation.unshelve(id));
    if (_allocation.framedCalls.contains(id)) _leaveAfter(id);
  }
}
