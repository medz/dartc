/// Statements and expressions that select by constants, in every shape that
/// the cases can have.
/// [Switch expression](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L2650-L2670)
library;

enum Color { red, green, blue, black, white }

/// Texts of one length, of several, without and with characters above 0xff.
String _word(String text) => switch (text) {
  'if' || 'do' => 'short',
  '' => 'empty',
  'while' => 'loop',
  'white' => 'color',
  'if' => 'never',
  'длина' => 'wide',
  _ => 'name',
};

int _count(List<String> texts) {
  var count = 0, last = 0;
  for (final text in texts) {
    switch (text) {
      case 'one':
        count += 1;
      again:
      case 'two':
        count += 2;
      case 'three' || 'third':
        last = 3;
        continue again;
      case 'four':
        break;
      default:
        last = -1;
    }
  }
  return count * 10 + last;
}

String _light(Color color) => switch (color) {
  .red || .green || .blue => 'light',
  .black => 'none',
  .white => 'all',
};

String _first(Color color) => switch (color) {
  .blue => 'blue',
  .black => 'black',
  .red => 'red',
  final other => other.name,
};

/// The cases change a variable, and one of them never ends.
int _number(int value) {
  var seen = 0;
  final result = switch (value) {
    -9223372036854775808 => seen = 1,
    9223372036854775807 => seen = 2,
    0 => throw StateError('zero'),
    40 || 41 || 42 => ++seen + ++seen,
    _ => seen,
  };
  return result * 10 + seen;
}

String _guarded(String text, bool open) => switch (text) {
  'a' when open => 'open a',
  'a' => 'a',
  'b' => 'b',
  'c' => 'c',
  _ => '-',
};

/// Without a case for the others the statement goes on after it.
List<String> _known(Iterable<String> texts) {
  final known = <String>[];
  for (final text in texts) {
    switch (text) {
      case 'x':
        known.add('1');
      case 'y':
        known.add('2');
      case 'z':
        known.add('3');
    }
  }
  return known;
}

void main() {
  final made = ['wh', 'длин'].map((t) => t + (t == 'wh' ? 'ile' : 'а'));
  print(['if', 'do', '', 'white', 'whale', 'i', ...made].map(_word));
  print(_count(['one', 'three', 'third', 'two', 'four']));
  print(_count(['one', 'three', 'five']));
  print(Color.values.map(_light));
  print(Color.values.map(_first));
  print([1 << 63, ~(1 << 63), 41, 43, -1].map(_number));
  try {
    print(_number(0));
  } on StateError catch (e) {
    print(e.message);
  }
  print([_guarded('a', true), _guarded('a', false), _guarded('d', true)]);
  print(_known(['z', 'w', 'x', '', 'y', 'xy']));
}
