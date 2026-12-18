part of '../dartc_lowering.dart';

/// How C enters a function directly: under the export mutex at `mutex`,
/// and with `rewinds`, reusing the young memory a call allocated once it
/// returns, unless a refill replaced the grant meanwhile.
typedef CEntry = ({String? mutex, bool rewinds});

const exportLock = (library: 'libc', name: 'pthread_mutex_lock');
const exportUnlock = (library: 'libc', name: 'pthread_mutex_unlock');

typedef _Entered = ({
  ValueId? mutex,
  ValueId? heap,
  ValueId? cursor,
  ValueId? grant,
});

extension on _Lowering {
  /// Takes the lock before anything reads heap state, then notes where
  /// young memory stands.
  void _enter(CEntry entry) {
    final mutex = entry.mutex == null ? null : _add(DataAddress(entry.mutex!));
    if (mutex != null) _add(CallDirect(exportLock, [mutex]));
    final heap = entry.rewinds ? _add(DataAddress(heapState)) : null;
    _entered = (
      mutex: mutex,
      heap: heap,
      cursor: heap == null ? null : _add(LoadWord(heap, .word, youngCursor)),
      grant: heap == null ? null : _add(LoadWord(heap, .word, youngGrant)),
    );
  }

  /// Stores only the cursor read on entry, so the next call does not wait
  /// for what this one allocated, then releases the lock.
  Return _leave(_Entered entered, Return end) {
    if (entered.heap case final heap?) {
      final reuse = _label(), exit = _label();
      final now = _add(LoadWord(heap, .word, youngGrant));
      final same = _add(EqualI64(entered.grant!, now));
      _split(Branch(same, Edge(reuse), Edge(exit)), reuse, const []);
      _add(StoreWord(heap, entered.cursor!, .word, youngCursor));
      _split(Jump(Edge(exit)), exit, const []);
    }
    if (entered.mutex case final mutex?) {
      _add(CallDirect(exportUnlock, [mutex]));
    }
    return end;
  }
}
