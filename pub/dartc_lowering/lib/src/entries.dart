part of '../dartc_lowering.dart';

/// How C enters a function directly: under the export mutex at `mutex`,
/// and with `rewinds`, reusing the young memory a call allocated once it
/// returns, unless a refill replaced the grant meanwhile.
typedef CEntry = ({
  String? mutex,
  bool reentrantHeap,
  bool rewinds,

  EntryIsolate isolate,
  ForeignPrototype? prototype,
});

const exportLock = Declaration(library: 'libc', name: 'pthread_mutex_lock');
const exportUnlock = Declaration(library: 'libc', name: 'pthread_mutex_unlock');

typedef _Entered = ({
  String? mutex,
  ValueId? cursor,
  ValueId? grant,
  ValueId? isolate,
});

extension on _Lowering {
  WordOp? _function(ValueId id, FunctionOp op) => switch (op) {
    FunctionReference(:final target) => DataAddress(symbol!(target)),
    SelectedFunction() => _selected(op),
    FunctionTable() => throw StateError('A table that code reads: $op'),
    CaughtObject() => LoadReference(_add(DataAddress(caughtObject))),
    FrameRecord() => FrameAddress(),
    FunctionNames() => DataAddress(functionNames),
    StaticCall() => _call(id, op),
    Invoke() => _invoke(id, op),
    Activate() || Suspend() => throw StateError('An unsplit activation: $op'),
  };

  /// The table holds the distance from itself to each function.
  WordOp _selected(SelectedFunction op) {
    final table = _add(DataAddress(symbol!(op.table)));
    final at = _add(SubProductI64(table, op.index, _number(-4)));
    return AddI64(table, _add(SignExtendI32(_add(LoadWord(at, .word32)))));
  }

  WordOp? _invoke(ValueId id, Invoke call) => _returned(
    id,
    call.signature,
    CallAddress(
      call.function,
      call.arguments,
      abi: call.signature,
      collects: heapCalls.collecting.isNotEmpty,
    ),
  );

  /// Defines each lane that the call [op] returns.
  WordOp? _returned(ValueId id, CallSignature signature, WordOp op) {
    if (signature.resultLanes.length < 2) return op;
    _definitions.add((id, op));
    for (final (i, lane) in _fields(id).indexed.skip(1)) {
      _definitions.add((lane, ResultLane(id, i)));
    }
    return null;
  }

  WordOp? _call(ValueId id, StaticCall call) {
    switch (call.target) {
      case claimCallbacks:
        return StoreWord(
          _add(DataAddress(callbackOwner)),
          _add(callbackThread.identity),
          .word,
        );
      case checkCallbackThread:
        return _checkOwner();
      case resumeNative:
        return StoreWord(
          _add(DataAddress(suspendedFrames)),
          call.arguments.single,
          .word,
        );
      case integerString when _digits.containsKey(id):
        return _framedDigits(call.arguments.single, _digits[id]!);
    }
    final bytes = _frames?[call.target] ?? 0;
    return _returned(
      id,
      call.signature,
      CallDirect(
        call.target,
        bytes == 0 ? call.arguments : [...call.arguments, _add(_space(bytes))],
        signature: call.signature,
        collects: heapCalls.collecting.contains(call.target),
      ),
    );
  }

  Null _none(ValueId _) => null;

  /// The word for the isolate that the thread is in. Returns if there is none.
  ValueId _enteredByThread() {
    final place = _add(DataAddress(symbol!(sharedWord)));
    // The word after the shared one is one more than the key.
    final key = _add(SubI64(_add(LoadWord(place, .word, 8)), _number(1)));
    final isolate = _add(CallDirect(threadValue, [key]));
    final stop = _label(), live = _label();
    _split(Branch(isolate, Edge(live), Edge(stop)), stop, const []);
    _split(Return(_number(0)), live, const [], cold: true);
    return isolate;
  }

  /// Takes the lock before anything reads heap state, then notes where
  /// young memory stands.
  void _enter(CEntry entry) {
    // C can have used the register for something else.
    final isolate = switch (entry.isolate) {
      .current => null,
      .ofThread => CopyI64(_enteredByThread()),
      .ofOnlyThread => _none(_enteredByThread()),
      .ofContext => LoadWord(
        function.blocks.first.parameters.last,
        .word,
        trampolineIsolate,
      ),
      .fresh => CallDirect(openIsolate, [_number(0)]),
    };
    final outer = isolate == null ? null : _add(SwapIsolate(_add(isolate)));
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
        _add(CallDirect(abortProcess, []));
        _split(Jump(Edge(stop)), live, const [], cold: true);
      }
    }
    final heap = entry.rewinds ? _add(DataAddress(heapState)) : null;
    _entered = (
      mutex: entry.mutex,
      cursor: heap == null ? null : _add(LoadWord(heap, .word, youngCursor)),
      grant: heap == null ? null : _add(LoadWord(heap, .word, youngGrant)),
      isolate: outer,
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
    if (entered.isolate case final outer?) {
      if (entry!.isolate == .fresh) _add(CallDirect(closeIsolate, []));
      _add(SwapIsolate(outer));
    }
    return end;
  }
}
