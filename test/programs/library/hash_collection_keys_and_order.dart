import 'dart:collection';

// All keys collide, but only equal ids are the same value key.
final class Key(final int id) {
  @override
  int get hashCode => 0;
  @override
  bool operator ==(Object other) => other is Key && other.id == id;
}

void main() {
  final first = Key(1), equal = Key(1), other = Key(2);
  final map = <Key, int>{}
    ..[first] = 10
    ..[other] = 20
    ..[equal] = 11;
  print(
    '${map.length} ${map[equal]} ${map.keys.map((k) => k.id).join()}',
  ); // expect: 2 11 12
  print(map.remove(equal)); // expect: 11
  map[equal] = 12;
  print(
    '${map.keys.map((k) => k.id).join()} ${map[Key(3)]}',
  ); // expect: 21 null

  final set = HashSet<Key>()..add(first);
  print(
    '${set.add(equal)} ${set.add(other)} ${set.contains(Key(3))}',
  ); // expect: false true false
  final pass = set.toList(), again = set.toList();
  print(
    pass.length == 2 && pass[0] == again[0] && pass[1] == again[1],
  ); // expect: true
  print('${set.remove(equal)} ${set.contains(first)} ${set.contains(other)}');
  // expect: true false true

  final identity = LinkedHashMap<Key, int>.identity()..[first] = 1;
  final identities = HashSet<Key>.identity()..add(first);
  print(
    '${identity[equal]} ${identities.contains(equal)}',
  ); // expect: null false
  identity[equal] = 2;
  identities.add(equal);
  print(
    '${identity[first]} ${identity[equal]} ${identities.length}',
  ); // expect: 1 2 2

  final numeric = <num, int>{}..[1] = 9;
  numeric[1.0] = 8;
  print(
    '${numeric.length} ${numeric[1]} ${numeric.remove(1.0)}',
  ); // expect: 1 8 8
  final text = String.fromCharCodes([100, 97, 114, 116]);
  final words = HashSet<String>()..add(text);
  print(
    '${words.contains('dart')} ${words.add('dart')} ${words.length}',
  ); // expect: true false 1
}
