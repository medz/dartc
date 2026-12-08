import 'dart:isolate';

int starts = 0;
int balance = initialize();
int initialize() => ++starts + 19;
int change(int amount) => balance += amount;

Future<List<int>> child(int amount) => Isolate.run(() {
  final first = change(amount);
  balance -= 3;
  return [first, change(0), starts];
});

Future<void> main() async {
  print(change(3));
  print(await child(5));
  balance = 99;
  print(await child(-2));
  print([change(0), starts]);
}
