final class Key(int initial) {
  int id = initial;
}

final class Root(final Key key);

int read(Key? value) => value == null ? -1 : value.id;

Key? insert(Expando<Key> links, Key index, Key? result) {
  links[index] = Key(61);
  return result;
}

WeakReference<Key> connect(Expando<Key> first, Expando<Key> last, Key key) {
  // After return the key must keep both values through the two properties.
  final middle = Key(17);
  final value = Key(40);
  last[middle] = value;
  first[key] = middle;
  return WeakReference(value);
}

int check(Key key) {
  final first = Expando<Key>('links');
  final last = Expando<Key>('links');
  final watch = connect(first, last, key);
  final sameNumber = Key(key.id);
  if (first[sameNumber] != null) return 1;
  if (last[key] != null) return 2;
  // The outer removal must see the insertion by its right operand.
  first[sameNumber] = insert(first, sameNumber, null);
  if (first[sameNumber] != null) return 6;
  // A cleared link precedes the one for key.
  final held = Root(key);
  final live = first[held.key];
  if (live == null) return 3;
  final found = last[live];
  if (found == null) return 4;
  found.id = 41;
  final observed = read(watch.target);
  first[key] = Key(23);
  first[sameNumber] = found;
  final alias = Root(sameNumber);
  final replacement = read(first[key]);
  first[key] = null;
  if (first[held.key] != null) return 5;
  // The alias sees 41. The replacement is 23. Removing it leaves 41.
  return observed * 10000 + replacement * 100 + read(first[alias.key]);
}

void main() {
  print(check(Key(3)));
}
