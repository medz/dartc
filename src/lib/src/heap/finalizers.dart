// What C does after objects of the program are gone.
import 'collector.dart';
import 'machine.dart';

// Where a call of C has its first word, its function and the bytes of the
// stack.
const _word = 0, _target = 136, _stackBytes = 144;

// Where the results of a call are, which one that was made can still have.
const _results = 160;

/// Calls the functions of C of the entries whose values are gone, and forgets
/// those and the detached ones.
void finalizeNative() => _finalize(isEnd: false);

/// Calls the functions of C of all entries, as the isolate ends.
void finalizeAll() {
  if (heap != 0) _finalize(isEnd: true);
}

/// Whether the functions of C of entries are being called. A collection that
/// one of them causes only adds the entries it finds done after the others,
/// so that each is called once the one before it has returned.
int _isDraining = 0;

/// What the frame of the innermost call of C was as that run started. Calls
/// of C that a function of an entry makes have its call there instead.
int _drainingFrom = 0;

/// Whether the call of C that was made with [outer] as the frame of the call
/// before it is that of the function of an entry. The official runtime calls
/// those outside the isolate, where nothing can be thrown to Dart.
bool isFinalizerCall(int outer) =>
    _isDraining != 0 && outer == _drainingFrom;

void _finalize({required bool isEnd}) {
  final block = callBlock(), results = block + _results;
  // A collection can come while the results of a call are being taken. They
  // are kept without allocating.
  final a = load64(results), b = load64(results + 8);
  final c = load64(results + 16), d = load64(results + 24);
  final e = load64(results + 32), f = load64(results + 40);
  // The entries are kept the last first. Those that are done are taken in
  // the order in which they were made, as the official runtime has them.
  // Those that are done are kept until their functions are called, as those
  // can allocate, so that the collector runs, and this again.
  final draining = drainingEntries();
  var before = nativeEntries(), done = 0;
  for (var entry = load64(before); entry != 0; entry = load64(before)) {
    final next = entryNext(entry);
    final function = load64(entryFunction(entry));
    if (function != 0 && !isEnd && load64(entryValue(entry)) != 0) {
      before = next;
      continue;
    }
    store64(before, load64(next));
    store64(next, done);
    done = entry;
  }
  // After those that a run that this interrupted has left.
  var end = draining;
  while (load64(end) != 0) {
    end = entryNext(load64(end));
  }
  store64(end, done);
  if (_isDraining == 0) _drain(block, draining);
  store64(results, a);
  store64(results + 8, b);
  store64(results + 16, c);
  store64(results + 24, d);
  store64(results + 32, e);
  store64(results + 40, f);
}

/// Calls the functions of C of the entries of [draining], the first first,
/// taking each from there before its function is called.
void _drain(int block, int draining) {
  _isDraining = 1;
  _drainingFrom = load64(nativeFrame());
  for (var entry = load64(draining); entry != 0; entry = load64(draining)) {
    final next = entryNext(entry), place = entryFunction(entry);
    store64(draining, load64(next));
    store64(next, 0);
    final function = load64(place);
    if (function == 0) continue;
    store64(place, 0);
    store64(block + _word, load64(entryArgument(entry)));
    store64(block + _target, function);
    store64(block + _stackBytes, 0);
    callNative(block);
  }
  _isDraining = 0;
}
