part of '../dartc_lowering.dart';

/// How C enters a function directly: under the export mutex at `mutex`,
/// and with `rewinds`, reusing the young memory a call allocated once it
/// returns, unless a refill replaced the grant meanwhile.
typedef CEntry = ({
  String? mutex,
  bool reentrantHeap,
  bool rewinds,
  ForeignPrototype? prototype,
});

const exportLock = (library: 'libc', name: 'pthread_mutex_lock');
const exportUnlock = (library: 'libc', name: 'pthread_mutex_unlock');

typedef _Entered = ({String? mutex, ValueId? cursor, ValueId? grant});

extension on _Lowering {
  WordOp? _function(ValueId id, FunctionOp op) => switch (op) {
    FunctionReference(:final target) => DataAddress(symbol!(target)),
    CaughtObject() => LoadReference(_add(DataAddress(caughtObject))),
    StaticCall() => _call(id, op),
    Invoke(:final function, :final arguments) => CallAddress(
      function,
      arguments,
      collects: heapCalls.collecting.isNotEmpty,
    ),
  };

  WordOp? _call(ValueId id, StaticCall call) {
    switch (call.target) {
      case checkCallbackThread:
        return _checkOwner();
      case callbackStorage:
        return DataAddress(callbackScalars);
      case resumeNative:
        return StoreWord(
          _add(DataAddress(suspendedFrames)),
          call.arguments.single,
          .word,
        );
    }
    if (_area case final area? when area.target == call.target) {
      return _constructIn(id, call, area);
    }
    final bytes = _frames?[call.target] ?? 0;
    final arguments = _spread(call.arguments, call.signature);
    final op = CallDirect(
      call.target,
      bytes == 0 ? arguments : [...arguments, _add(_space(bytes))],
      signature: _laneSignature(call.signature),
      collects: heapCalls.collecting.contains(call.target),
    );
    if (call.signature.recordResult < 2) return op;
    _definitions.add((id, op));
    for (final (i, lane) in _fields(id).indexed.skip(1)) {
      _definitions.add((lane, ResultLane(id, i)));
    }
    return null;
  }

  /// Takes the lock before anything reads heap state, then notes where
  /// young memory stands.
  void _enter(CEntry entry) {
    if (entry.mutex case final mutex?) {
      _add(CallDirect(exportLock, [_add(DataAddress(mutex))]));
      if (entry.reentrantHeap) {
        // A recursive lock alone cannot keep its owner out after unloading.
        final frames = _add(
          LoadWord(_add(DataAddress(suspendedFrames)), .word),
        );
        final closed = _add(EqualI64(frames, _number(releasedFrames)));
        final stop = _label(), live = _label();
        _split(Branch(closed, Edge(stop), Edge(live)), stop, const []);
        _split(
          Return(_add(CallDirect(abortProcess, []))),
          live,
          const [],
          cold: true,
        );
      }
    }
    final heap = entry.rewinds ? _add(DataAddress(heapState)) : null;
    _entered = (
      mutex: entry.mutex,
      cursor: heap == null ? null : _add(LoadWord(heap, .word, youngCursor)),
      grant: heap == null ? null : _add(LoadWord(heap, .word, youngGrant)),
    );
  }

  /// Stores only the cursor read on entry, so the next call does not wait
  /// for what this one allocated, then releases the lock. Each address is
  /// formed again here: one instruction, where holding it through the body
  /// would take a preserved register.
  Return _leave(_Entered entered, Return end) {
    if ((entered.cursor, entered.grant) case (final cursor?, final grant?)) {
      final reuse = _label(), exit = _label();
      final heap = _add(DataAddress(heapState));
      final now = _add(LoadWord(heap, .word, youngGrant));
      final same = _add(EqualI64(grant, now));
      _split(Branch(same, Edge(reuse), Edge(exit)), reuse, const []);
      _add(StoreWord(heap, cursor, .word, youngCursor));
      _split(Jump(Edge(exit)), exit, const []);
    }
    if (entered.mutex case final mutex?) {
      _add(CallDirect(exportUnlock, [_add(DataAddress(mutex))]));
    }
    return end;
  }
}
