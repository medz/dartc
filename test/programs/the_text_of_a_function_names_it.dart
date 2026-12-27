// Neither the specification nor the documentation of Function says what the
// toString of a function tells. It is the only way to the name of one, and
// packages such as petitparser read it.
class Pages {
  Pages();
  Pages.named();
  void login() {}
  static void home() {}
}

class Box<T> {
  T same(T value) => value;
}

extension on int {
  int twice() => this * 2;
}

void top() {}
T same<T>(T value) => value;

String? nameOf(Function f) =>
    RegExp("from Function '([^']+)':").firstMatch('$f')?[1];

void show(Object? object) => print(object);

void main() {
  int local(String a, {int? b}) => a.length;
  print(top);
  print(top.toString());
  print(Pages.home);
  print(Pages().login);
  print(Pages.new);
  print(Pages.named);
  print(local);
  print(() => 3);
  print(same);
  print(same<int>);
  print(Box<int>().same);
  print(3.twice);
  print('a'.contains);
  print((nameOf(top), nameOf(Pages().login), nameOf(local)));

  final Map<String, Function> routes = {
    '/': Pages.home,
    '/login': Pages().login,
  };
  print(routes);
  routes.forEach((path, handler) => print('$path $handler'));
  print(<Object>[top, 1]);
  print(const [top]);

  // Only the name of a function that a program has as an object shows here.
  show(Pages.home);
  show([top]);
  Function? none;
  print(none ?? 'none');
  final Object either = routes.isEmpty ? 0 : top;
  show(either);
}
