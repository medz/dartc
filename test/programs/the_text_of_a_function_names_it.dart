// Neither the specification nor the documentation of Function says what the
// toString of a function tells. It is the only way to the name of one.
class Pages {
  Pages();
  Pages.named();
  void login() {}
  int Function() maker() =>
      () => 1;
  void Function()? found((int, int) at) => null;
  (int, String) pair() => (1, '');
  static void home() {}
}

class Box<T> {
  Box();
  Box.of(T value);
  T same(T value) => value;
}

extension on int {
  int twice() => this * 2;
}

extension type Id(int value) {
  Id.next(this.value);
}

void top() {}
T bounded<T extends void Function(List<int>)>(T value) => value;
void other() {}
void another() {}
void inList() {}
void joined() {}
void logged() {}
void nested() {}
void inRecord() {}
void deep() {}
T same<T>(T value) => value;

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
  print(Box<int>.new);
  print(Box<int>.of);
  print(Id.new);
  print(Id.next);
  print(Pages().maker);
  print(Pages().found);
  print(Pages().pair);
  print(bounded);
  print(<T>(T value) => value);
  () {
    void inner() {}
    print(inner);
  }();
  print('a'.contains);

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
  final Object number = routes.isEmpty ? 0 : 'text';
  final Object either = routes.isEmpty ? number : other;
  show(either);
  show(switch (routes.length) {
    2 => another,
    _ => number,
  });
  print(<Function>[inList].toString());
  print(<Function>[joined].join());
  <void Function(Object)>[show, print].first(logged);
  print({'GET': (nested, 'doc')});
  print([(1, field: inRecord)]);
  print({
    'a': {
      'b': [deep],
    },
  });
}
