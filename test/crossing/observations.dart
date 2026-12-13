import 'dart:async';
import 'dart:ffi';

final class Key(final int id);

Key fresh(int value) => Key(value + 1);

final links = Expando<Key>('links');
final tail = Expando<Key>('links');

WeakReference<Key> connect(Key first) {
  final middle = fresh(first.id);
  final last = fresh(middle.id);
  tail[middle] = last;
  links[first] = middle;
  return WeakReference(last);
}

Object? collectInCaller(Object? root, Object? value) {
  for (var i = 0; i < 20; i++) {
    if (fresh(i).id != i + 1) throw 'lost allocation';
  }
  return root == null ? root : value;
}

Object? across(Object? root, Object? value, int which) {
  final result = collectInCaller(fresh(which), value);
  return which == 0 ? root : result;
}

bool busy = false;
final delivered = <int>{};

final events = runZoned(
  () => Finalizer<int>((token) {
    if (busy ||
        Zone.current[#context] != 4 ||
        token != 3 ||
        !delivered.add(token)) {
      print('invalid delivery');
    }
  }),
  zoneValues: {#context: 4},
);

WeakReference<Key> release(Key detach) {
  final target = fresh(20);
  events.attach(target, 1, detach: detach);
  events.attach(target, 2, detach: detach);
  events.attach(target, 3, detach: target);
  events.detach(detach);
  links[target] = target;
  return WeakReference(target);
}

void main() {
  for (final key in <Object>[
    1,
    0.25,
    'key',
    true,
    (1, 2),
    Pointer<Void>.fromAddress(16),
  ]) {
    try {
      WeakReference<Object>(key);
    } catch (_) {
      continue;
    }
    throw 'invalid weak target';
  }
  final first = fresh(5);
  final end = connect(first);
  final key = fresh(5);
  if (links[key] != null || tail[first] != null) throw 'identity';
  events.attach(first, 0, detach: key);
  busy = true;
  final optional = release(fresh(19));
  final live = across(first, end, 0) as Key;
  final middle = links[live]!;
  final last = tail[middle]!;
  if (last.id != 8 || !identical(end.target, last)) throw 'chain';
  final seen = optional.target;
  if (seen != null && seen.id != 21) throw 'cleared reference';
  links[live] = null;
  if (links[first] != null) throw 'remove';
  events.detach(key);
  busy = false;
  print('observed');
}
