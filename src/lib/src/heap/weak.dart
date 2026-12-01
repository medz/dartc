import 'heap_state.dart';
import 'machine.dart';

// Kinds of classes, in their records. What is weak is told by the offsets after
// those of other references. References have a target and a link; properties a
// key, its value and a link; entries a value, what detaches them, a finalizer,
// the function of C and what it takes, bytes outside and a link. The queue has
// only the first entry.
const _references = 2, _properties = 3, _entries = 4, _queues = 5;

/// The bits of the kind in its word, above which there is more about the class.
const kindBits = 127;

/// Notes the marked [object], which is of a weak [kind].
void noteWeak(int object, int record, int kind) {
  if (kind == _queues) {
    store64(heap + queueOffset, object + load32(record + 8));
    return;
  }
  final link = object + weakField(object, kind == _entries ? 6 : kind - 1);
  // It can be scanned again.
  if (load64(link) != 0) return;
  final list = heap + weakOffset + kind * 8, first = load64(list);
  store64(link, first == 0 ? 1 : first);
  store64(list, object);
}

/// Where the weak [object] has a field, of which [index] tells the place among
/// those that are not marked.
int weakField(int object, int index) {
  final table = classTable();
  final record = table + load32(table + load32(object) * 4);
  return load32(record + 8 + (load32(record) + index) * 4);
}

/// What was noted before the object that has [link], or 0.
int _unlink(int link) {
  final next = load64(link);
  store64(link, 0);
  return next == 1 ? 0 : next;
}

bool isAlive(int object) =>
    object == 0 ||
    object & 1 != 0 ||
    load32(object + flagsOffset) &
            (load64(heap + sweepMaskOffset) | fixedBit) !=
        0;

/// Detaches the list of live objects of this weak kind.
int _takeWeak(int kind) {
  final list = heap + weakOffset + kind * 8, first = load64(list);
  store64(list, 0);
  return first == 1 ? 0 : first;
}

void clearReferences() {
  var reference = _takeWeak(_references);
  while (reference != 0) {
    final target = reference + weakField(reference, 0);
    if (!isAlive(load64(target))) store64(target, 0);
    reference = _unlink(reference + weakField(reference, 1));
  }
}

/// Clears the properties that are left, as their keys are not alive.
void clearProperties() {
  var property = _takeWeak(_properties);
  while (property != 0) {
    store64(property + weakField(property, 0), 0);
    store64(property + weakField(property, 1), 0);
    property = _unlink(property + weakField(property, 2));
  }
}

/// Puts the entries of finalizers whose values are not alive into the queue.
void clearEntries() {
  var entry = _takeWeak(_entries);
  while (entry != 0) {
    for (var i = 1; i <= 2; i++) {
      final field = entry + weakField(entry, i);
      if (!isAlive(load64(field))) store64(field, 0);
    }
    final value = entry + weakField(entry, 0);
    if (!isAlive(load64(value))) {
      store64(value, 0);
      final bytes = entry + weakField(entry, 5);
      store64(
        heap + outsideOffset,
        load64(heap + outsideOffset) - load64(bytes),
      );
      store64(bytes, 0);
      final queue = load64(heap + queueOffset);
      if (queue != 0 && load64(entry + weakField(entry, 2)) != 0) {
        store64(entryNext(entry), load64(queue));
        store64(queue, entry);
      }
    }
    entry = _unlink(entry + weakField(entry, 6));
  }
}

/// Keeps the [entry] that has a function of C and no finalizer, until
/// [nativeEntries] no longer has it.
void keepNative(int entry) {
  store64(entryNext(entry), load64(heap + nativesOffset));
  store64(heap + nativesOffset, entry);
}

/// Where the first entry whose function of C is about to be called is, which
/// is kept until then; each has the next.
int drainingEntries() => heap + drainingOffset;

/// Where the first entry kept for its function of C is; each has the next.
int nativeEntries() => heap + nativesOffset;

/// Where [entry] has the next one, in the queue or among those that are kept.
/// The second of its other references is that.
int entryNext(int entry) {
  final table = classTable();
  final record = table + load32(table + load32(entry) * 4);
  return entry + load32(record + 12);
}

/// Where [entry] has its value, which is 0 once that is gone.
int entryValue(int entry) => entry + weakField(entry, 0);

/// Where [entry] has the function of C to call.
int entryFunction(int entry) => entry + weakField(entry, 3);

/// Where [entry] has what that takes.
int entryArgument(int entry) => entry + weakField(entry, 4);

/// Where the list of ephemerons to process begins.
int propertiesHead() => heap + weakOffset + _properties * 8;
