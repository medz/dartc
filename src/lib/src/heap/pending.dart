// The stack of objects whose fields are still to be marked, or of old objects
// whose fields changed.
import 'heap_state.dart';
import 'machine.dart';

// Where the stack is, its bytes, and the bytes in use.
const pendingOffset = 24, pendingBytesOffset = 32, pendingEndOffset = 40;

/// Pushes [object], growing the stack if needed. Returns whether it fit.
bool pushPending(int object) {
  final end = load64(heap + pendingEndOffset);
  if (end == load64(heap + pendingBytesOffset) && !_growPending()) {
    return false;
  }
  store64(load64(heap + pendingOffset) + end, object);
  store64(heap + pendingEndOffset, end + 8);
  return true;
}

bool _growPending() {
  final old = load64(heap + pendingOffset);
  final bytes = load64(heap + pendingBytesOffset);
  final grown = mapMemory(bytes * 2);
  if (grown == 0) return false;
  for (var at = 0; at < bytes; at += 8) {
    store64(grown + at, load64(old + at));
  }
  unmapMemory(old, bytes);
  store64(heap + pendingOffset, grown);
  store64(heap + pendingBytesOffset, bytes * 2);
  return true;
}
