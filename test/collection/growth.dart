/// Growing storage keeps the old storage across an allocation. Nothing else
/// here keeps a reference across a call, and only the storage names its items.
final class Item(final int value);

void main() {
  final all = <Item>[];
  for (var i = 0; i < 300; i++) {
    all.add(Item(i));
  }
  var total = 0;
  for (var i = 0; i < all.length; i++) {
    total += all[i].value;
  }
  print(total);
}
