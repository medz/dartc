// The run-time type of a record is made of those of its fields.
// [Record members](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/records/feature-specification.md#L723-L771)

class G<T> {
  Type get t => T;
}

final class Cell {
  @override
  Type get runtimeType => String;
}

int read<T>(Object? value) => switch (value) {
  (T _, :int n) => n,
  _ => -1,
};

void main() {
  var r = (1, 'a', x: 2.0);
  print(r.runtimeType);
  Object o = r;
  print(o.runtimeType);
  print(o.runtimeType == r.runtimeType);
  print((1, 2).runtimeType == (3, 4).runtimeType);
  print((1, 'a').runtimeType == (3, 4).runtimeType);
  print(G<(int, String)>().t);
  Object p = (G<int>(), null);
  print(p.runtimeType);
  print(
    {(1, x: G<int>()).runtimeType: 7}[int == num
        ? int
        : (2, x: G<int>()).runtimeType],
  );
  print((1, 'a').runtimeType == G<(int, String)>().t);
  print((null, f: (1,)).runtimeType == typeOf<(Null, {(int,) f})>());
  print(typeOf<({int b, String a})>() == (a: 's', b: 1).runtimeType);
  print(typeOf<(int,)?>() == (1,).runtimeType);
  // Record fields have their actual types, even with a getter of their own.
  for (final cell in <Cell?>[Cell(), null]) {
    print((inner: (cell, 1), flag: true).runtimeType);
  }
  // These records share a box. Neither its tag nor the first construction
  // determines the type of the first field.
  for (final value in <Object?>[(Cell(), n: 2), ('s', n: 3), (null, n: 4)]) {
    print('${value.runtimeType} ${read<Cell>(value)} ${read<String>(value)}');
  }
}

Type typeOf<T>() => T;
