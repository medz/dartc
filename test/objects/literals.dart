// The [elements of a literal](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L10257-L10265)
// are evaluated in order, each with all its effects before the next. A literal
// that fails gives nothing, but what ran before it stays done.

final log = <Object?>[];

T logged<T>(T value) {
  log.add(value);
  return value;
}

Never failed() => throw StateError('failed');

final class Counted(final int count) extends Iterable<int> {
  @override
  Iterator<int> get iterator => Counter(count);
}

final class Counter(final int count) implements Iterator<int> {
  @override
  int current = 0;

  @override
  bool moveNext() {
    log.add('move');
    return ++current <= count;
  }
}

void show(Object? Function() literal) {
  log.clear();
  try {
    print(literal());
  } on Error catch (e) {
    print(e is StateError ? e.message : 'refused');
  }
  print('  $log');
}

const fixed = [1, 2], unique = {1, 2}, named = {'a': 1};

void main(List<String> args) {
  final yes = args.isEmpty, no = !yes;
  final int? none = yes ? null : 1, some = yes ? 5 : null;
  final List<int>? nothing = yes ? null : [1];

  show(
    () => [
      if (logged(yes)) logged(1) else logged(2),
      if (logged(no)) logged(3),
      ...Counted(2),
      logged(4),
      ...?nothing,
      for (var i = 6; i < 8; i++) logged(i),
      ?logged(none),
      ?logged(some),
    ],
  );
  show(() => [logged(1), ...Counted(1), if (yes) failed(), logged(2)]);
  // What an element changes is not seen by those before it.
  final few = [7, 8];
  show(() => [logged(1), ...few, few.removeLast(), ...few, logged(few.length)]);
  show(() => [0, for (final n in few) logged(n + 1), 3]);
  // [Keys](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L10301-L10306) come before their
  // values. A key met [again](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L11732-L11736) gets the new value at its old
  // place.
  show(
    () => {
      logged('a'): logged(1),
      logged('b'): logged(2),
      logged('a'): logged(3),
      ...{'c': 4, 'b': 5},
    },
  );
  show(() => {logged('a'): logged(1), logged('b'): failed(), logged('c'): 1});
  show(() => {logged(1): 0, 2: 2, 3: 3, 4: 4, 5: 5, logged(1): 6});
  // Without its [key](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.8/null-aware-elements/feature-specification.md#L525-L528)
  // an entry does not ask for its value.
  show(
    () => {
      ?logged(none): logged(1),
      logged(2): ?logged(none),
      ?logged(some): ?logged(some),
    },
  );
  // A set [keeps](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L11538-L11543) the first
  // of equal elements.
  show(() => {logged(2), logged(1), logged(2.0), ...Counted(3)});
  final dynamic text = yes ? 'text' : [1];
  show(() => <int>[logged(1), ...text]);
  final dynamic mixed = yes ? [1, 'x'] : [1];
  show(() => <int>[...mixed, logged(2)]);

  // Only literals that are [not constant](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L10707-L10710)
  // can change or are new each time.
  List<int> list() => [1, 2];
  print('${identical(list(), list())} ${identical(fixed, const [1, 2])}');
  print(identical(fixed, const <num>[1, 2]));
  for (final change in <void Function()>[
    () => fixed[0] = 3,
    () => fixed.add(3),
    () => unique.add(3),
    () => named['a'] = 2,
    () => list().add(3),
    () => ({...unique}).add(3),
    () => ({...named})['a'] = 2,
  ]) {
    try {
      change();
      print('changed');
    } on Error {
      print('constant');
    }
  }
  print('$fixed $unique $named');
}
