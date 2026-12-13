// The key stays live. The only strong path to its data follows two
// Expando edges. The timing of Dart callbacks is deliberately unrestricted.
import 'dart:async';

final class Node(final int value);

Node create(int n) => Node(n + 1);

final data = Expando<Node>();
final delivered = <int>{};
var synchronous = false;
final cleanup = Finalizer<int>((token) {
  if (synchronous || token < 0 || !delivered.add(token)) throw 'event $token';
});

void attach(Node key, int index) {
  synchronous = true;
  final first = create(index);
  data[key] = first;
  data[first] = create(index + 1);
  cleanup.attach(first, index);
  final detach = Object();
  cleanup.attach(first, -1, detach: detach);
  cleanup.detach(detach);
  synchronous = false;
}

Future<void> main() async {
  final key = Node(0);
  final weak = WeakReference(key);
  for (var i = 0; i < 64; i++) {
    attach(key, i);
    if (i % 16 == 0) await Future<void>.delayed(Duration.zero);
    if (!identical(weak.target, key) ||
        data[data[key]!]!.value != i + 2 ||
        delivered.contains(i)) {
      throw 'weak $i';
    }
  }
  data[key] = null;
  if (data[key] != null) throw 'attached';
  print('ok');
}
