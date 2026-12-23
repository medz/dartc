// An enum value has its index before the fields that the enum declares. Its
// name and its text come from the declaration.
// [Enums](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L7295-L7311)

enum Color { red, green, blue }

mixin Loud {
  String shout() => '${this}!';
}

enum Planet with Loud implements Comparable<Planet> {
  earth(5.97, 6371),
  mars(0.64, 3389),
  tiny.small();

  const Planet(this.mass, this.radius);
  const Planet.small() : mass = 0.5, radius = 1;
  final double mass;
  final int radius;
  double get density => mass / radius;
  bool operator >(Planet o) => mass > o.mass;
  @override
  int compareTo(Planet o) => radius - o.radius;
}

enum G<T> {
  i<int>(3),
  s<String>('x');

  const G(this.v);
  final T v;
  T get(T? o) => o ?? v;
}

String name(Color c) => c == Color.red ? 'R' : c.name;
void main() {
  print(Color.green);
  print(Color.blue.index);
  print(name(Color.red));
  print(name(Color.blue));
  Planet p = Planet.mars;
  print(p.mass);
  print(p.radius);
  print(p.density);
  print(p.shout());
  print(p.compareTo(Planet.earth));
  print(Planet.tiny.mass);
  print(p);
  print(p == Planet.mars);
  print(identical(p, Planet.earth));
  print(p.index);
  print(p.name);
  print(G.i.v + 1);
  print(G.s.get(null));
  print(G.s);
  print(G.i.get(4));
}
