// Maps and sets that grow, change and shrink agree with lists of pairs, with
// keys that are integers, strings and doubles, in the order they were added.
var seed = 11;
int next(int below) =>
    (seed = (seed * 1103515245 + 12345) & 0x7fffffff) % below;

Object key() => switch (next(3)) {
  0 => next(200) - 100,
  1 => 'k${next(150)}',
  _ => next(100) / 4,
};

void main() {
  final map = <Object, int>{}, set = <Object>{};
  final keys = <Object>[], values = <int>[];
  var wrong = 0;
  for (var step = 0; step < 4000; step++) {
    final k = key(), at = keys.indexOf(k);
    switch (next(4)) {
      case 0 || 1:
        map[k] = step;
        set.add(k);
        if (at < 0) {
          keys.add(k);
          values.add(step);
        } else {
          values[at] = step;
        }
      case 2:
        map.remove(k);
        set.remove(k);
        if (at >= 0) {
          keys.removeAt(at);
          values.removeAt(at);
        }
      default:
        if (map[k] != (at < 0 ? null : values[at])) wrong++;
        if (set.contains(k) != at >= 0) wrong++;
    }
  }
  if (map.length != keys.length || set.length != keys.length) wrong++;
  var i = 0;
  map.forEach((k, v) {
    if (k != keys[i] || v != values[i]) wrong++;
    i++;
  });
  i = 0;
  for (final k in set) {
    if (k != keys[i++]) wrong++;
  }
  print('$wrong ${keys.length}'); // expect: 0 247
}
