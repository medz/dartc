/// Lists that outgrow their storage once it is old, at every place in a line,
/// one that grows while it is being sorted, and what grows where it is.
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
  print(growing(200));
}

/// What was allocated last grows over memory that others have used. The slots
/// that it gains are null, and those that it had stay. Counts what differs.
int growing(int rounds) {
  var wrong = 0;
  for (var round = 1; round <= rounds; round++) {
    final waste = List<int>.filled(4000, -1);
    if (waste.last != -1) wrong++;
    final item = Item(round, 0), items = <Item?>[item];
    for (var length = 2; length < 3000; length += length ~/ 2 + round) {
      items.length = length;
    }
    wrong += items.where((item) => item != null).length - 1;
    final numbers = <int?>[round];
    for (var length = 2; length < 3000; length += length ~/ 2 + round) {
      numbers.length = length;
    }
    wrong += numbers.where((n) => n != null).length - 1;
    final pairs = <(int, Item)>[], text = StringBuffer(), wide = StringBuffer();
    for (var i = 0; i < 300; i++) {
      pairs.add((i, item));
      text.write(i % 10);
      wide.write(i.isEven ? 'a' : '水');
    }
    for (var i = 0; i < 300; i++) {
      if (pairs[i].$1 != i || pairs[i].$2.list != round) wrong++;
      if ('$text'.codeUnitAt(i) != 0x30 + i % 10) wrong++;
      if ('$wide'.codeUnitAt(i) != (i.isEven ? 0x61 : 0x6c34)) wrong++;
    }
  }
  return wrong;
}
