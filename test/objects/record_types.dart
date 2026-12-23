// The run-time type of a record is made of those of its fields.
// [Record members](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/records/feature-specification.md#L723-L771)

class G<T> {
  Type get t => T;
}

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
}

Type typeOf<T>() => T;
