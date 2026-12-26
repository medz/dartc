import 'words_of_the_language_name_things.dart' as show;

/// An annotation can be any constant, also one with the name of a modifier.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L8369-L8373)
const required = 1, late = 2, covariant = 3;

class A {
  A({@required this.x = 0, @show.late required this.static});

  @covariant
  final int x;
  final int static;

  int get(@required int set, {@late int? part}) => set + (part ?? static);

  int Function(int external) => external * 2;
}

int operator({@required required int required}) => required;

T typedef<T>(@covariant T as) => as;

void main() {
  @required
  final a = A(static: 5);
  print((a.x, a.static, a.get(1), a.get(1, part: 2), a.Function(4)));
  int Function(int late) => late + required;
  @late
  var async = Function(late);
  async += operator(required: async);
  print((async, typedef<int>(covariant)));
}
