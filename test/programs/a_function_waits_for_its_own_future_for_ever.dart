// A function goes on after an await once the future is done, and its own future
// is done only when it ends. An await of what is no future waits for its turn.
// https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L16877-L16901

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
