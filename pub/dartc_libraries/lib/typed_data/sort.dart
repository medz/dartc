part of 'typed_data.dart';

/// Sorts [list] in increasing order in place.
void _sortIntegers<L extends TypedDataList<int>>(_Elements<int, L> list) =>
    list.elementSizeInBytes == 1
    ? _countingSort(list)
    : _sortRange(list, 0, list.length, 2 * list.length.bitLength);

/// Counts how often each of the 256 values of a byte occurs.
void _countingSort<L extends TypedDataList<int>>(_Elements<int, L> list) {
  final counts = Int64List(256);
  final least = list is Int8List ? -128 : 0;
  for (var i = 0; i < list.length; i++) {
    counts[list._get(i) - least]++;
  }
  var at = 0;
  for (var value = 0; value < 256; value++) {
    for (final end = at + counts[value]; at < end; at++) {
      list._put(at, value + least);
    }
  }
}

/// Quicksort of the elements from [start] to [end], which turns to heapsort
/// after [depth] partitions so that no input takes quadratic time.
void _sortRange<L extends TypedDataList<int>>(
  _Elements<int, L> list,
  int start,
  int end,
  int depth,
) {
  while (end - start > 24) {
    if (depth-- == 0) {
      _heapSort(list, start, end);
      return;
    }
    final middle = _partition(list, start, end);
    if (middle - start < end - middle) {
      _sortRange(list, start, middle, depth);
      start = middle;
    } else {
      _sortRange(list, middle, end, depth);
      end = middle;
    }
  }
  for (var i = start + 1; i < end; i++) {
    final value = list._get(i);
    var at = i;
    for (; at > start && list._get(at - 1) > value; at--) {
      list._put(at, list._get(at - 1));
    }
    list._put(at, value);
  }
}

/// Splits the range at the median of three elements into two parts that are
/// not empty, the first with no element above any of the second.
int _partition<L extends TypedDataList<int>>(
  _Elements<int, L> list,
  int start,
  int end,
) {
  final a = list._get(start);
  final b = list._get(start + (end - start) ~/ 2);
  final c = list._get(end - 1);
  final pivot = math.max(math.min(a, b), math.min(math.max(a, b), c));
  var low = start;
  var high = end - 1;
  while (true) {
    while (list._get(low) < pivot) {
      low++;
    }
    while (list._get(high) > pivot) {
      high--;
    }
    if (low >= high) return low == start ? start + 1 : low;
    final value = list._get(low);
    list
      .._put(low++, list._get(high))
      .._put(high--, value);
  }
}

void _heapSort<L extends TypedDataList<int>>(
  _Elements<int, L> list,
  int start,
  int end,
) {
  final count = end - start;
  for (var root = count ~/ 2 - 1; root >= 0; root--) {
    _siftDown(list, start, root, count, list._get(start + root));
  }
  for (var last = count - 1; last > 0; last--) {
    final value = list._get(start + last);
    list._put(start + last, list._get(start));
    _siftDown(list, start, 0, last, value);
  }
}

/// Puts [value] below [root] of the heap of [count] elements at [start].
void _siftDown<L extends TypedDataList<int>>(
  _Elements<int, L> list,
  int start,
  int root,
  int count,
  int value,
) {
  while (true) {
    var child = 2 * root + 1;
    if (child >= count) break;
    if (child + 1 < count &&
        list._get(start + child) < list._get(start + child + 1)) {
      child++;
    }
    if (list._get(start + child) <= value) break;
    list._put(start + root, list._get(start + child));
    root = child;
  }
  list._put(start + root, value);
}
