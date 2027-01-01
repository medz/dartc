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
      if (!tail) _called(site.line);
    }
    if (tail) return;
    _return(id);
    _moveAll(_allocation.resultMoves(id, signature));
    _moveAll(_allocation.unshelve(id));
    if (_allocation.framedCalls.contains(id)) _leaveAfter(id);
  }

  /// The call that was emitted last, which returns to here, has [line].
  void _called(SourceLine? line) {
    if (line == null) return;
    if (_lines.isEmpty) _lines = [];
    _lines.add((offset: _words.length * 4, line: line, isNoted: line.isNoted));
  }

  void _indirectCall(ValueId id, CallAddress site) {
    final signature = site.abi ?? const CallSignature();
    // x8 carries the address of an indirect result. x17 is free
    // throughout moves into registers (cycles go through x16).
    final through = site.through;
    final (:target, :moves) = _allocation.indirectMoves(
      id,
      site,
      signature.indirectResult || through != null ? _right : 8,
    );
    if (_allocation.framedCalls.contains(id)) _enterFor(id);
    _moveAll(_allocation.shelve(id));
    _moveAll(moves);
    if (_allocation.tailCalls.contains(id)) {
      if (_framed) _restoreFrame();
      return _words.add(jumpRegister(target));
    }
    if (through == null) {
      _words.add(callRegister(target));
    } else {
      if (target != _right) _words.add(move(_right, target));
      _calls.add(CallSite(_words.length * 4, symbolOf(through)));
      _words.add(call(0));
    }
    _called(site.line);
    _return(id);
    _moveAll(_allocation.resultMoves(id, signature));
    _moveAll(_allocation.unshelve(id));
    if (_allocation.framedCalls.contains(id)) _leaveAfter(id);
  }

  /// Makes [value] the isolate and gives the one before it. Nothing reads
  /// the one that an entry leaves when it returns.
  void _swapIsolate(ValueId id, ValueId value) {
    final next = _read(value, _left);
    if (_allocation.uses(id) == 0) {
      _words.add(move(28, next));
      return;
    }
    final old = _target(id) == next ? _right : _target(id);
    _words
      ..add(move(old, 28))
      ..add(move(28, next));
    _write(id, old);
  }
}
