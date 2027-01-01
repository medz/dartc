part of 'runtime.dart';

/// The bytes of an array that are remembered together. An array of less than
/// four times as many is remembered as a whole.
const _partBits = 10, _leastParted = 4 << _partBits - 3;

/// Adds [object] to the remembered list, after a reference was stored into it,
/// if it has a mark and is not there. A young collection would not visit it.
void remember(int object) {
  final heap = _Heap(heapState());
  if (loadUint8(object + armedPlace) != 0) {
    store8(object + armedPlace, 0);
    final top = heap[heapWorkTop];
    store64(top, object);
    heap[heapWorkTop] = top + 8;
  }
}

/// As [remember], but of a long [array] only the part in which the element at
/// [index] is.
///
/// The marks of a wide object use the words for its two ends and the second
/// one. Of those between, one tells for each part where it ends if it is
/// remembered. The list then has two words for it, as if a trace had left its
/// elements: the address of that word, with the second bit set, in the place of
/// the end, and where the part begins with the lowest bit set.
void rememberElement(int array, int index) {
  if (loadUint8(array + armedPlace) == 0) return;
  if (loadInt64(array + countPlace) < _leastParted) return remember(array);
  final heap = _Heap(heapState()), start = heap.start;
  final part = index >>> _partBits - 3;
  // Past the words for the first end and for what lies between.
  final mark =
      start +
      (marksEnd(_heapBits) - 8 * 3) -
      ((array - start >>> 9) + part) * 8;
  if (loadInt64(mark) != 0) return;
  final from = array + (part << _partBits);
  // Read again, since no register is left to keep it in.
  final last = array + loadInt64(array + countPlace) * 8;
  final end = from + (1 << _partBits);
  store64(mark, (end < last ? end : last) + elementsPlace);
  final top = heap[heapWorkTop];
  store64(top, mark + 2);
  store64(top + 8, from + elementsPlace + 1);
  heap[heapWorkTop] = top + 16;
}
