/// The only set has keys of one class, and only it loses some. So the code that
/// removes keys knows their class, while a map shares the code that adds them.
/// Both must see the same table.
void main() {
  final connections = <Connection>{}, ages = <String, int>{};
  for (var i = 0; i < 9; i++) {
    ages['$i'] = i;
    final first = Connection(), second = Connection();
    for (final each in [first, second]) {
      connections.add(each);
      if (!connections.remove(each)) throw StateError('$i is not there');
      if (connections.isNotEmpty) throw StateError('$i is still there');
    }
    connections
      ..add(first)
      ..add(second)
      ..remove(first);
    if (connections.contains(first) || !connections.contains(second)) {
      throw StateError('$i removed the other');
    }
    connections.remove(second);
  }
  if (ages['8'] != 8) throw StateError('$ages');
}

final class Connection();
