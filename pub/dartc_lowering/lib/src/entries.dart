part of '../dartc_lowering.dart';

/// How C enters a function directly: under the export mutex at `mutex`,
/// and with `rewinds`, reusing the young memory a call allocated once it
/// returns, unless a refill replaced the grant meanwhile. With `wordLock`
/// the mutex is a private 32-bit word that is zero when free, one when
/// held and two when a contender waits. The entry takes and releases it in
/// line and calls out only to wait or to wake.
typedef CEntry = ({
  String? mutex,
  bool wordLock,
  bool reentrantHeap,
  bool rewinds,

  EntryIsolate isolate,
  ForeignPrototype? prototype,

  /// Whether a library with several isolates has it, and whether that can start
  /// workers.
  bool isOfLibrary,
  bool reaps,
});

const exportLock = Declaration(library: 'libc', name: 'pthread_mutex_lock');
const exportUnlock = Declaration(library: 'libc', name: 'pthread_mutex_unlock');

typedef _Entered = ({
  String? mutex,
  bool wordLock,
  ValueId? cursor,
  ValueId? grant,
  ValueId? isolate,
});

extension on _Lowering {
  WordOp? _function(ValueId id, FunctionOp op) => switch (op) {
    FunctionReference(:final target) => DataAddress(symbol!(target)),
    SelectedFunction(:final index, :final table) ||
    SelectedConstant(:final index, :final table) => _selected(index, table),
    TableOp() => throw StateError('A table that code reads: $op'),
    CaughtObject() => LoadReference(_add(DataAddress(caughtObject))),
    FrameRecord() => FrameAddress(),
    FunctionNames() => DataAddress(functionNames),
    StaticCall() => _call(id, op),
    Invoke() => _invoke(id, op),
    Activate() || Suspend() => throw StateError('An unsplit activation: $op'),
  };

  /// The table holds the distance from itself to each of its targets.
  WordOp _selected(ValueId index, Declaration id) {
    final table = _add(DataAddress(symbol!(id)));
    final at = _add(SubProductI64(table, index, _number(-4)));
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
      line: call.line,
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
      // The only word needs no key.
      case makeThreadKey when threadWord != null:
        return ConstI64(0);
      case setThreadValue when threadWord != null:
        final [_, value] = call.arguments;
        return StoreWord(_add(ThreadPointer()), value, .word, threadWord!);
      // Without a heap there is nothing that a collection could free, and none
      // has ever run.
      case accountExternal || countCollections when !hasHeap:
        return ConstI64(0);
      case integerString when _digits.containsKey(id):
        return _framedDigits(call.arguments.single, _digits[id]!);
      case swapIsolate:
        return SwapIsolate(call.arguments.single);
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
        line: call.line,
      ),
    );
  }

  Null _none(ValueId _) => null;

  /// The word for the isolate that the thread is in. Returns if there is none.
  ValueId _enteredByThread() {
    final isolate = _add(_threadValue());
    final stop = _label(), live = _label();
    _split(Branch(isolate, Edge(live), Edge(stop)), stop, const []);
    _split(Return(_number(0)), live, const [], cold: true);
    return isolate;
  }

  WordOp _threadValue() {
    if (threadWord case final at?) {
      return LoadWord(_add(ThreadPointer()), .word, at);
    }
    final place = _add(DataAddress(symbol!(sharedWord)));
    // The word after the shared one is one more than the key.
    final key = _add(SubI64(_add(LoadWord(place, .word, 8)), _number(1)));
    return CallDirect(threadValue, [key]);
  }

  void _lock(CEntry entry) {
    if (entry.mutex case final mutex?) {
      final lock = _add(DataAddress(mutex));
      if (entry.wordLock) {
        _takeWord(lock);
      } else {
        _add(CallDirect(exportLock, [lock]));
      }
    }
  }

  /// Continue in the conditional block and return the label after it.
  BlockId _when(ValueId test, {bool zero = false}) {
    final body = _label(), done = _label();
    final yes = Edge(body), no = Edge(done);
    _split(
      zero ? Branch(test, no, yes) : Branch(test, yes, no),
      body,
      const [],
    );
    return done;
  }

  void _resumeAt(BlockId done) => _split(Jump(Edge(done)), done, const []);

  void _abortIf(ValueId test, {bool zero = false}) {
    final live = _when(test, zero: zero);
    _add(CallDirect(abortProcess, const []));
    _split(Jump(Edge(_segment)), live, const [], cold: true);
  }

  /// Aborts after another thread released the heap while this entry waited
  /// for its lock. A recursive lock alone cannot keep its owner out.
  void _checkReleased(CEntry entry) {
    if (entry.mutex == null || !entry.reentrantHeap) return;
    final frames = _add(LoadWord(_add(DataAddress(suspendedFrames)), .word));
    final closed = _add(EqualI64(frames, _number(releasedFrames)));
    _abortIf(closed);
  }

  /// A word that the isolates of a library share.
  ValueId _shared(int at) =>
      _add(LoadWord(_add(DataAddress(symbol!(sharedWord))), .word, at));

  /// Goes on with the value of this thread, or zero if there is none.
  ValueId _threadIsolate() {
    final key = _shared(8), known = _label(), done = _label(), found = _fresh();
    _split(
      Branch(key, Edge(known), Edge(done, [_add(ConstI64(0))])),
      known,
      const [],
    );
    final value = _add(
      CallDirect(threadValue, [_add(SubI64(key, _number(1)))]),
    );
    _split(Jump(Edge(done, [value])), done, [found]);
    return found;
  }

  /// The isolate that an export of a library enters. That of the host needs the
  /// lock, which also orders who opens it.
  ValueId _hostIsolate(CEntry entry) {
    final own = _threadIsolate();
    final missing = _label(), found = _label(), isolate = _fresh();
    _split(Branch(own, Edge(found, [own]), Edge(missing)), missing, const []);
    if (entry.mutex != null) {
      _lock(entry);
      final host = _shared(libraryHosts), open = _label();
      _split(Branch(host, Edge(found, [host]), Edge(open)), open, const []);
    }
    final made = _add(
      CallDirect(entry.mutex == null ? openThreadHost : openHost, []),
    );
    _split(Jump(Edge(found, [made])), found, [isolate], cold: true);
    return isolate;
  }

  /// Only the thread that is in the isolate can use it. Those of the host take
  /// turns with the one that they share.
  void _enterOwner(CEntry entry, ValueId isolate) {
    final check = _label(), done = _label();
    if (entry.mutex != null) {
      final isShared = _add(EqualI64(isolate, _shared(libraryHosts)));
      final take = _label();
      _split(Branch(isShared, Edge(take), Edge(check)), take, const []);
      _lock(entry);
      _split(Jump(Edge(done)), check, const []);
    } else {
      _split(Jump(Edge(check)), check, const []);
    }
    _abortIf(_add(EqualI64(isolate, _threadIsolate())), zero: true);
    _resumeAt(done);
  }

  /// Leaves the lock if this is the isolate that the host shares, and waits for
  /// the workers that have begun to end if C goes on.
  void _leaveLibrary(CEntry entry) {
    final here = _add(DataAddress(isolateState));
    // Others can change it once they have the lock.
    final frames = entry.reaps
        ? _add(LoadWord(_add(DataAddress(suspendedFrames)), .word))
        : null;
    if (entry.mutex case final mutex?) {
      final isShared = _add(EqualI64(here, _shared(libraryHosts)));
      final done = _when(isShared);
      _add(CallDirect(exportUnlock, [_add(DataAddress(mutex))]));
      _resumeAt(done);
    }
    if (frames != null) {
      final done = _when(_shared(workersLeaving));
      final outer = _when(frames, zero: true);
      _add(CallDirect(reapWorkers, []));
      _split(Jump(Edge(outer)), outer, const [], cold: true);
      _resumeAt(done);
    }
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
      .libraryRoot || .hostThread => CopyI64(_hostIsolate(entry)),
    };
    final entered = isolate == null ? null : _add(isolate);
    if (entry.isOfLibrary) {
      if (entry.isolate == .ofContext) _enterOwner(entry, entered!);
    } else {
      _lock(entry);
      _checkReleased(entry);
    }
    final outer = entered == null ? null : _add(SwapIsolate(entered));
    final heap = entry.rewinds ? _add(DataAddress(heapState)) : null;
    _entered = (
      mutex: entry.mutex,
      wordLock: entry.wordLock,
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
      final heap = _add(DataAddress(heapState));
      final now = _add(LoadWord(heap, .word, youngGrant));
      final same = _add(EqualI64(grant, now));
      final exit = _when(same);
      _add(StoreWord(heap, cursor, .word, youngCursor));
      _resumeAt(exit);
    }
    if (entry!.isOfLibrary) {
      _leaveLibrary(entry!);
    } else if (entered.mutex case final mutex?) {
      final lock = _add(DataAddress(mutex));
      if (entered.wordLock) {
        _releaseWord(lock);
      } else {
        _add(CallDirect(exportUnlock, [lock]));
      }
    }
    if (entered.isolate case final outer?) {
      if (entry!.isolate == .fresh) _add(CallDirect(closeIsolate, []));
      _add(SwapIsolate(outer));
    }
    return end;
  }

  /// Takes a free word lock. A held one sends the entry to wait for it as
  /// a contender.
  void _takeWord(ValueId lock) {
    final found = _add(TryLock32(lock));
    final held = _when(found);
    // A short branch over the call takes fewer bytes than a cold block.
    _add(CallDirect(linuxContend, [lock]));
    _resumeAt(held);
  }

  /// Frees the word lock. One becomes zero. Two, which a waiting contender
  /// left, becomes one, and only then must the release finish freeing the
  /// word and wake a contender.
  void _releaseWord(ValueId lock) {
    final left = _add(ReleaseLock32(lock));
    final done = _when(left);
    _add(CallDirect(linuxWakeContender, [lock]));
    _resumeAt(done);
  }
}
