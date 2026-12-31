// What a deferred prefix names fails until its import was executed, before
// any argument is evaluated.
// https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L20392-L20452
import 'support/deferred_library.dart' deferred as later;
import 'support/deferred_library.dart' as now;

abstract class Other {
  factory Other() = later.OtherItem;

  int get n;
}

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
  attempt('redirected constructor', () => Other().n);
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
