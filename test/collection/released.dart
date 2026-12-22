/// Lists that outgrow their storage once it is old, at every place in a line,
/// and one that grows while it is being sorted.
final class Item(final int list, final int index);

void main() {
  final lists = [for (var i = 0; i < 16; i++) <Item>[]];
  final counts = [for (var i = 0; i < 16; i++) <int>[]];
  final spacers = <Object>[];
  for (var index = 0; index < 1100; index++) {
    for (var i = 0; i < lists.length; i++) {
      if (index > 70 * (i + 1)) continue;
      lists[i].add(Item(i, index));
      counts[i].add(i ^ index);
      if (index % 37 == i) spacers.add(Item(i, -1));
    }
  }
  var wrong = 0, seen = 0;
  for (var i = 0; i < lists.length; i++) {
    for (var index = 0; index < lists[i].length; index++) {
      final item = lists[i][index];
      if (item.list != i || item.index != index) wrong++;
      if (counts[i][index] != i ^ index) wrong++;
      seen++;
    }
  }
  print('$seen $wrong ${spacers.length}');

  final sorted = [for (var i = 0; i < 300; i++) Item(0, i * 7 % 300)];
  sorted.sort((a, b) {
    if (sorted.length < 900) sorted.add(Item(1, sorted.length));
    return a.index - b.index;
  });
  // What the sort did to the first ones is open. The others are as added.
  var added = 0;
  for (var i = 300; i < sorted.length; i++) {
    if (sorted[i].list == 1 && sorted[i].index == i) added++;
  }
  print('${sorted.length} $added');
}
