// What a deferred prefix names fails until its import was executed, before
// any argument is evaluated.
// https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20390-L20450
import 'support/deferred_library.dart' deferred as later;
import 'support/deferred_library.dart' as now;

int argument(int n) {
  print('argument $n');
  return n;
}

void attempt(String name, Object? Function() use) {
  try {
    print('$name: ${use()}');
  } on Error {
    print('$name failed');
  }
}

void attemptAll() {
  attempt('call', () => later.twice(argument(1)));
  attempt('getter', () => later.value);
  attempt('setter', () => later.value = argument(2));
  attempt('compound', () => later.value += argument(3));
  attempt('constant', () => later.limit);
  attempt('function', () => later.function(argument(4)));
  attempt('tear-off', () => identical(later.twice, now.twice));
  attempt('type', () => later.Item == now.Item);
  attempt('constructor', () => later.Item(argument(5)).n);
  attempt('static method', () => later.Item.next());
  attempt('static field', () => later.Item.count++);
}

Future<void> main() async {
  attemptAll();
  final load = later.loadLibrary;
  print(load == later.loadLibrary);
  final loaded = load();
  attempt('too early', () => later.limit);
  await loaded;
  attemptAll();
  await later.loadLibrary();
  print('${now.value} ${now.Item.count}');
}
