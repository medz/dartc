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
      // Without a heap there is nothing that a collection could free.
      case accountExternal when !hasHeap:
        return ConstI64(0);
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

  /// Aborts after another thread released the heap while this entry waited
  /// for its lock. A recursive lock alone cannot keep its owner out.
  void _checkReleased(CEntry entry) {
    if (entry.mutex == null || !entry.reentrantHeap) return;
    final frames = _add(LoadWord(_add(DataAddress(suspendedFrames)), .word));
    final closed = _add(EqualI64(frames, _number(releasedFrames)));
    final stop = _label(), live = _label();
    _split(Branch(closed, Edge(stop), Edge(live)), stop, const []);
    _add(CallDirect(abortProcess, []));
    _split(Jump(Edge(stop)), live, const [], cold: true);
  }

  /// The root isolate of a library, opening it the first time. Called with
  /// the export lock held.
  ValueId _libraryRoot() {
    final slot = _add(DataAddress(symbol!(libraryRootIsolate)));
    final held = _add(LoadWord(slot, .word));
    final open = _label(), join = _label();
    final root = _fresh();
    _split(Branch(held, Edge(join, [held]), Edge(open)), open, const []);
    final made = _add(CallDirect(openIsolate, [_number(0)]));
    final stop = _label(), save = _label();
    _split(Branch(made, Edge(save), Edge(stop)), stop, const []);
    _add(CallDirect(abortProcess, []));
    _split(Jump(Edge(stop)), save, const [], cold: true);
    _add(StoreWord(slot, made, .word));
    _split(Jump(Edge(join, [made])), join, [root]);
    return root;
  }

  /// A worker calling C can receive a callback while the root waits for it
  /// with the export lock held. Only the root takes that lock.
  void _onRoot(CEntry entry, void Function() action) {
    if (entry.isolate != .ofContext || entry.mutex == null) {
      action();
      return;
    }
    final root = _add(
      LoadWord(_add(DataAddress(symbol!(libraryRootIsolate))), .word),
    );
    final here = _add(DataAddress(isolateState));
    final take = _label(), done = _label();
    _split(
      Branch(_add(EqualI64(here, root)), Edge(take), Edge(done)),
      take,
      const [],
    );
    action();
    _split(Jump(Edge(done)), done, const []);
  }

  /// Takes the lock before anything reads heap state, then notes where
  /// young memory stands.
  void _enter(CEntry entry) {
    ValueId? outer;
    if (entry.isolate == .libraryRoot) {
      // The lock orders who opens the root isolate and the state of its heap.
      _lock(entry);
      outer = _add(SwapIsolate(_libraryRoot()));
      _checkReleased(entry);
    } else {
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
        .libraryRoot => throw StateError('Handled above'),
      };
      outer = isolate == null ? null : _add(SwapIsolate(_add(isolate)));
      _onRoot(entry, () {
        _lock(entry);
        _checkReleased(entry);
      });
    }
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
      final reuse = _label(), exit = _label();
      final heap = _add(DataAddress(heapState));
      final now = _add(LoadWord(heap, .word, youngGrant));
      final same = _add(EqualI64(grant, now));
      _split(Branch(same, Edge(reuse), Edge(exit)), reuse, const []);
      _add(StoreWord(heap, cursor, .word, youngCursor));
      _split(Jump(Edge(exit)), exit, const []);
    }
    if (entered.mutex case final mutex?) {
      _onRoot(entry!, () {
        if (entry!.isolate == .libraryRoot || entry!.isolate == .ofContext) {
          final frames = _add(
            LoadWord(_add(DataAddress(suspendedFrames)), .word),
          );
          final wait = _label(), done = _label();
          _split(Branch(frames, Edge(done), Edge(wait)), wait, const []);
          _add(CallDirect(joinLibraryIsolates, []));
          _split(Jump(Edge(done)), done, const []);
        }
        final lock = _add(DataAddress(mutex));
        if (entered.wordLock) {
          _releaseWord(lock);
        } else {
          _add(CallDirect(exportUnlock, [lock]));
        }
      });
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
    final wait = _label(), held = _label();
    _split(Branch(found, Edge(wait), Edge(held)), wait, const []);
    // A short branch over the call takes fewer bytes than a cold block.
    _add(CallDirect(linuxContend, [lock]));
    _split(Jump(Edge(held)), held, const []);
  }

  /// Frees the word lock. One becomes zero. Two, which a waiting contender
  /// left, becomes one, and only then must the release finish freeing the
  /// word and wake a contender.
  void _releaseWord(ValueId lock) {
    final left = _add(ReleaseLock32(lock));
    final wake = _label(), done = _label();
    _split(Branch(left, Edge(wake), Edge(done)), wake, const []);
    _add(CallDirect(linuxWakeContender, [lock]));
    _split(Jump(Edge(done)), done, const []);
  }
}
