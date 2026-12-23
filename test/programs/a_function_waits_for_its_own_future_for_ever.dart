// A function goes on after an await once the future is done, and its own future
// is done only when it ends. An await of what is no future waits for its turn.
// https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16875-L16899

late final Future<int> own;

Future<int> waiting() async {
  final before = await 1;
  print('waits after $before');
  final value = await own;
  print('goes on with $value');
  return value;
}

Future<void> main() async {
  own = waiting();
  print('called');
  print(await 'turn');
  await Future(() {});
  print('done');
}
