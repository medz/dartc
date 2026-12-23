// A list knows the type of its elements wherever it goes: a
// [test](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L17803-L17809) or a
// [cast](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L17884-L17895) asks the list and
// not what the program calls it.

Object choose(bool list) => list ? <int>[1, 2] : 'none';

String cast<T>(Object? value) {
  try {
    return '${(value as T).runtimeType == value.runtimeType}';
  } on TypeError {
    return 'refused';
  }
}

String told(Object? value) => switch (value) {
  List<int>(:final length) => 'int $length',
  List<String>(:final length) => 'String $length',
  List(:final length) => 'other $length',
  null => 'null',
  _ => 'no list',
};

final class Kept(final Object first, final List<String>? second);

List<String> joined(List<String> args, List<String> more, bool own) =>
    own ? args : more;

const table = [3, 1, 2];

void main(List<String> args) {
  List<int>? maybe;
  final value = choose(args.isEmpty);
  if (value is List<int>) maybe = value;
  print(maybe?.length ?? 0);

  final ints = <int>[1], texts = <String>['a', 'b'];
  final dynamic loose = args.isEmpty ? ints : texts;
  for (final list in [
    ints,
    texts,
    <num>[1],
    <int?>[1],
    1,
    null,
    loose,
  ]) {
    print(
      '${told(list)} ${cast<List<int>>(list)} ${cast<List<String>>(list)} '
      '${cast<List<num>>(list)} ${cast<List<int>?>(list)}',
    );
  }
  // All names of one list see the same changes.
  (loose as List).add(5);
  final numbers = args.isEmpty ? loose as List<num> : <num>[];
  final either = args.isEmpty ? ints : texts;
  ints.add(6);
  print('$numbers ${either.length} ${loose.length} ${loose is List<int>}');
  try {
    loose.add('x');
  } on TypeError {
    print('refused $ints');
  }

  // The arguments of the command are a list like others.
  final kept = Kept(args, args), more = ['x', 'y'];
  int count() => args.length + table.length;
  print('${told(kept.first)} ${identical(kept.first, kept.second)} ${count()}');
  print(joined(args, more, args.isNotEmpty));
}
