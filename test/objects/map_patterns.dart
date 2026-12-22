// Map patterns ask for a key, and whether it is present if null can be its value.
class Seen implements Map<String, int?> {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
  @override
  int? operator [](Object? k) {
    print('read $k');
    return k == 'a' ? 1 : null;
  }

  @override
  bool containsKey(Object? k) {
    print('has $k');
    return k == 'b';
  }
}

String kind(Object? o) => switch (o) {
  {'a': int x, 'b': String y} => 'ab $x $y',
  {'a': null} => 'null a',
  {'a': _} => 'has a',
  <int, List<int>>{1: [final x, ...final rest]} => 'list $x $rest',
  {1: {2: final z}} => 'deep $z',
  [_, ...] => 'list',
  Map() => 'map',
  _ => 'other',
};
void main() {
  print(kind({'a': 1, 'b': 'x'}));
  print(kind({'a': null}));
  print(kind({'a': 2}));
  print(
    kind(<int, List<int>>{
      1: [4, 5, 6],
    }),
  );
  print(
    kind({
      1: {2: 3},
    }),
  );
  print(kind({}));
  print(kind([1]));
  print(kind(3));
  dynamic fields = (kind, of: (int n) => n + 1);
  print('${fields.$1([1])} ${fields.of(2)}');
  final Map<String, int?> m = Seen();
  print(switch (m) {
    {'a': 2} => 'two',
    {'c': _} => 'c',
    {'b': 5} => 'five',
    {'b': null, 'a': final v} => 'b $v',
    _ => 'no',
  });
  final {'x': x, 'y': y} = {'x': 1, 'y': 2.5};
  print(x + y);
  var p = 0, q = '';
  ({'p': p, 'q': [q, _]} = <String, dynamic>{
    'p': 3,
    'q': ['s', 4],
  });
  print('$p $q');
  try {
    final {'z': int z} = {'x': 1};
    print(z);
  } on StateError {
    print('state');
  }
  for (final MapEntry(key: k, value: [a, ...]) in {
    'k': [7, 8],
  }.entries)
    print('$k $a');
}
