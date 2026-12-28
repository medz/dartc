/// Threads that mark a heap together leave many objects for later at once. On
/// Windows they are then the first to touch the same page of what keeps those.
void main() {
  final boxes = [for (var i = 0; i < 1000000; i++) Box(i)];
  final weak = [for (final box in boxes) WeakReference(box)];
  var lists = <List<int>>[];
  for (var round = 0; round < 20; round++) {
    lists = List.generate(300000, (i) => [i, round]);
  }
  var kept = 0;
  for (var i = 0; i < weak.length; i++) {
    if (identical(weak[i].target, boxes[i]) && boxes[i].number == i) kept++;
  }
  print('$kept ${lists.last}');
}

final class Box(final int number);
