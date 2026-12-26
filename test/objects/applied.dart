// Function.apply with every number of arguments and set of names that a
// function takes, and with others.
class A<T> {
  final List<T> items;
  final String text;
  A(this.items, {this.text = 'd', required int k});
  A.other(this.items, [this.text = 'o']);
  factory A.leads(List<T> items, {String text, required int k}) = A<T>;

  int add(int a, [int b = 7, List<Object> c = const []]) =>
      a + b + c.length + items.length;

  String show<U>(U u, {List<U> v = const [], String t = 't'}) =>
      '$u$v$t${items.length}';

  @override
  String toString() => 'A<$T>($items, $text)';
}

int zero() => 0;

int many(int a, int b, int c, int d, {int e = 5, int? f}) =>
    a + b * c - d + e + (f ?? 100);

String needs({required String who, int n = 1}) => '$who $n';

void main() {
  final functions = <Function>[
    zero,
    many,
    needs,
    A<int>.new,
    A<int>.other,
    A<int>.leads,
    A([1], k: 1).add,
    A([1, 2], k: 1).show,
    (x) => x,
    ({a}) => a,
  ];
  final lists = <List<Object?>?>[
    null,
    [],
    [1],
    [
      <int>[4],
    ],
    [1, 2],
    [
      1,
      2,
      [3],
    ],
    [1, 2, 3, 4],
    [1, 2, 3, 4, 5],
  ];
  final names = <Map<Symbol, dynamic>?>[
    null,
    {},
    {#text: 'x', #k: 2},
    {#k: 2},
    {#who: 'me'},
    {#who: 'me', #n: 3},
    {#e: 1},
    {#f: 1, #e: 2},
    {#t: 'q'},
    {#a: null},
    {#other: 1},
    {#v: 1},
  ];
  for (final f in functions) {
    final results = <Object?>[];
    var refused = 0, wrong = 0;
    for (final list in lists) {
      for (final map in names) {
        try {
          results.add(Function.apply(f, list, map));
        } on NoSuchMethodError {
          refused++;
        } on TypeError {
          wrong++;
        }
      }
    }
    print('$results $refused $wrong');
  }
}
