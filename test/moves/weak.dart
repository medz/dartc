// Weak references, and what an Expando or a Finalizer knows about an object,
// follow it when it moves in the same collection as they do.

final class Key(final int number);

final class Holder(final Key key);

void main() {
  final finalized = <int>[], finalizer = Finalizer<int>(finalized.add);
  final notes = Expando<int>();
  final holders = <Holder>[], weak = <WeakReference<Key>>[];
  for (var i = 0; i < 20000; i++) {
    final holder = Holder(Key(i));
    weak.add(WeakReference(holder.key));
    notes[holder.key] = i;
    finalizer.attach(holder, i, detach: holder.key);
    holders.add(holder);
    // One that nothing else holds, among those that live on.
    WeakReference(Key(-i));
  }
  var wrong = 0;
  for (final (i, holder) in holders.indexed) {
    if (!identical(weak[i].target, holder.key)) wrong++;
    if (notes[holder.key] != i || holder.key.number != i) wrong++;
  }
  print('wrong: $wrong, finalized: ${finalized.length}');
}
