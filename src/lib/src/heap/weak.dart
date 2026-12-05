import 'blocks.dart';
import 'heap_state.dart';
import 'layout.dart';
import 'machine.dart';

// What is weak is told by the offsets after those of other references.
// References have a target and a link; properties a key, its value and a link;
// entries a value, what detaches them, a finalizer, the function of C and what
// it takes, bytes outside and a link. The queue has only the first entry.

/// Notes the marked [object], which is of a weak [kind].
void noteWeak(int object, int record, int kind) {
  if (kind == ClassKinds.queues) {
    store64(heap + queueOffset, object + load32(record + ClassRecord.offsets));
    return;
  }
  final linkIndex = kind == ClassKinds.references
      ? 1
      : kind == ClassKinds.properties
      ? 2
      : 6;
  final link = object + weakField(object, linkIndex);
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
  return load32(record + ClassRecord.offsets + (load32(record) + index) * 4);
}

/// What was noted before the object that has [link], or 0.
int _unlink(int link) {
  final next = load64(link);
  store64(link, 0);
  return next == 1 ? 0 : next;
}

bool isAlive(int object) {
  if (object == 0 || object & 1 != 0) return true;
  final flags = load32(object + Objects.flagsOffset);
  if (flags & (load64(heap + sweepMaskOffset) | Objects.fixedFlag) != 0) {
    return true;
  }
  final block = blockOf(object);
  return hasBit(block + marksOffset, cellIndex(block, object));
}

/// Detaches the list of live objects of this weak kind.
int _takeWeak(int kind) {
  final list = heap + weakOffset + kind * 8, first = load64(list);
  store64(list, 0);
  return first == 1 ? 0 : first;
}

void clearReferences() {
  var reference = _takeWeak(ClassKinds.references);
  while (reference != 0) {
    final target = reference + weakField(reference, 0);
    if (!isAlive(load64(target))) store64(target, 0);
    reference = _unlink(reference + weakField(reference, 1));
  }
}

/// Clears the properties that are left, as their keys are not alive.
void clearProperties() {
  var property = _takeWeak(ClassKinds.properties);
  while (property != 0) {
    store64(property + weakField(property, 0), 0);
    store64(property + weakField(property, 1), 0);
    property = _unlink(property + weakField(property, 2));
  }
}

/// Puts the entries of finalizers whose values are not alive into the queue.
void clearEntries() {
  var entry = _takeWeak(ClassKinds.entries);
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
  return entry + load32(record + ClassRecord.offsets + 4);
}

/// Where [entry] has its value, which is 0 once that is gone.
int entryValue(int entry) => entry + weakField(entry, 0);

/// Where [entry] has the function of C to call.
int entryFunction(int entry) => entry + weakField(entry, 3);

/// Where [entry] has what that takes.
int entryArgument(int entry) => entry + weakField(entry, 4);

/// Where the list of ephemerons to process begins.
int propertiesHead() => heap + weakOffset + ClassKinds.properties * 8;
