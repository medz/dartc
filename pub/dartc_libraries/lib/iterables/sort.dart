part of 'iterables.dart';

/// The length of the runs that insertion sorts before they are merged.
const _run = 12;

/// How many sorts have not ended. What compares two elements may add to the
/// list that owns the slots, and then the sort goes on in the old ones. A sort
/// that fails counts for good.
int unfinishedSorts = 0;

/// Sorts the first [length] slots by [compare]. The sort is stable, and takes
/// no more comparisons for elements in order than there are elements.
void sortSlots<E>(
  Storage<E> slots,
  int length,
  int Function(E a, E b) compare,
) {
  unfinishedSorts++;
  _sortRuns(slots, length, compare);
  if (length > _run) _mergeRuns(slots, length, compare);
  unfinishedSorts--;
}

void _sortRuns<E>(
  Storage<E> slots,
  int length,
  int Function(E a, E b) compare,
) {
  for (var start = 0; start < length; start += _run) {
    final end = start + _run < length ? start + _run : length;
    for (var i = start + 1; i < end; i++) {
      final element = slots[i];
      var at = i;
      for (; at > start && compare(slots[at - 1], element) > 0; at--) {
        slots[at] = slots[at - 1];
      }
      slots[at] = element;
    }
  }
}

void _mergeRuns<E>(
  Storage<E> slots,
  int length,
  int Function(E a, E b) compare,
) {
  // Holds the first of two runs while they are merged.
  final first = Storage<E>(length);
  for (var width = _run; width < length; width *= 2) {
    for (var middle = width; middle < length; middle += 2 * width) {
      if (compare(slots[middle - 1], slots[middle]) <= 0) continue;
      final end = middle + width < length ? middle + width : length;
      first.copy(0, slots, middle - width, width);
      _merge(slots, middle - width, first, width, middle, end, compare);
    }
  }
}

/// Merges the [count] elements of [first] and those from [next] to [end] into
/// the slots from [at] on, which reach to [end].
void _merge<E>(
  Storage<E> slots,
  int at,
  Storage<E> first,
  int count,
  int next,
  int end,
  int Function(E a, E b) compare,
) {
  var taken = 0;
  while (taken < count && next < end) {
    final a = first[taken];
    final b = slots[next];
    if (compare(a, b) <= 0) {
      slots[at++] = a;
      taken++;
    } else {
      slots[at++] = b;
      next++;
    }
  }
  slots.copy(at, first, taken, count - taken);
}

/// Sorts elements that are [Comparable] to each other.
void sortNaturally<E>(Storage<E> slots, int length) {
  if (slots is Storage<int>) return _sortWords(slots as Storage<int>, length);
  if (slots is Storage<double>) {
    return _sortDoubles(slots as Storage<double>, length);
  }
  sortSlots(
    slots,
    length,
    (a, b) => Comparable.compare(a as Comparable, b as Comparable),
  );
}

/// As [sortSlots] without a call and without a branch that depends on data.
void _sortWords(Storage<int> slots, int length) {
  for (var start = 0; start < length; start += _run) {
    final end = start + _run < length ? start + _run : length;
    for (var i = start + 1; i < end; i++) {
      final word = slots[i];
      var at = i;
      for (; at > start && slots[at - 1] > word; at--) {
        slots[at] = slots[at - 1];
      }
      slots[at] = word;
    }
  }
  if (length <= _run) return;
  var from = slots;
  var to = Storage<int>(length);
  for (var width = _run; width < length; width *= 2) {
    for (var start = 0; start < length; start += 2 * width) {
      final middle = start + width < length ? start + width : length;
      final end = middle + width < length ? middle + width : length;
      _mergeWords(from, start, middle, end, to);
    }
    (from, to) = (to, from);
  }
  if (!identical(from, slots)) slots.copy(0, from, 0, length);
}

void _mergeWords(
  Storage<int> from,
  int start,
  int middle,
  int end,
  Storage<int> to,
) {
  var a = start;
  var b = middle;
  var at = start;
  while (a < middle && b < end) {
    final x = from[a];
    final y = from[b];
    final isFirst = x <= y;
    to[at++] = isFirst ? x : y;
    a += isFirst ? 1 : 0;
    b += isFirst ? 0 : 1;
  }
  to
    ..copy(at, from, a, middle - a)
    ..copy(at + middle - a, from, b, end - b);
}

/// Sorts the encodings as integers, in which the order of negative numbers is
/// reversed. Every NaN goes to the end.
void _sortDoubles(Storage<double> slots, int length) {
  final words = Storage<int>(length);
  var count = 0;
  for (var i = 0; i < length; i++) {
    if (slots[i].isNaN) continue;
    final bits = doubleBits(slots[i]);
    words[count++] = bits ^ bits >> 63 >>> 1;
  }
  _sortWords(words, count);
  for (var i = 0; i < count; i++) {
    final word = words[i];
    slots[i] = doubleFromBits(word ^ word >> 63 >>> 1);
  }
  for (var i = count; i < length; i++) {
    slots[i] = double.nan;
  }
}
