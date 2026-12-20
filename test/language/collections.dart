import 'dart:collection';

// Distinct keys 1 and 3 collide. Equal keys always hash alike.
int hash(int key) => key & 1;

int distinct(int key) {
  final set = HashSet<int>(hashCode: hash);
  set.addAll([3, key, 2, key]);
  print(set.contains(1) && set.contains(2) && set.contains(3));
  print(set.contains(4));
  print(set.join(','));
  print(set.join(','));
  return set.length;
}

int duplicates(int seed) => 4 - distinct(hash(seed));

void main() {
  print(duplicates(3));

  final linked = LinkedHashSet<int>(hashCode: hash)..addAll([3, 1, 2, 1]);
  final map = LinkedHashMap<int, int>(hashCode: hash)
    ..[3] = 30
    ..[1] = 10
    ..[2] = 20
    ..[1] = 11;
  print(linked.join(','));
  print(map.keys.join(','));
  print(map.values.join(','));
  linked.remove(3);
  linked.add(3);
  map.remove(3);
  map[3] = 31;
  print(linked.join(','));
  print(map.keys.join(','));
  print(map.values.join(','));

  final a = (x: 1, y: 2);
  final b = (y: 2, x: 1);
  print(a == b && a.hashCode == b.hashCode);
}
