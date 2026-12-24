/// An interpolation is the text of each part in order, whatever the size and
/// the width of the parts. The argument count moves every part. Adjacent
/// strings are one, wherever the text goes.
bool holds(String text, int at, String part) {
  for (var i = 0; i < part.length; i++) {
    if (text.codeUnitAt(at + i) != part.codeUnitAt(i)) return false;
  }
  return true;
}

int joined(String text, int start, String part, String digits) {
  final second = start + part.length + 2;
  final third = second + digits.length + 1;
  return text.length == third + part.length &&
          holds(text, start, part) &&
          holds(text, second, digits) &&
          holds(text, third, part)
      ? 1
      : 0;
}

void main(List<String> args) {
  final letters = 'abcdefghijklmnopqrstuvwxyz' * 4;
  var right = 0;
  for (var size = args.length; size <= 80; size++) {
    final part = letters.substring(0, size);
    final value = size * 1000003, digits = '$value';
    right += joined('$part, $value;$part', 0, part, digits);
    right += joined('水$part, $value;$part', 1, part, digits);
    final wide = '水$part';
    right += joined('$wide, $value;$wide', 0, wide, digits);
  }
  print(right);
  final low = -0x8000000000000000 + args.length;
  print('$low|${args.length}|${~low}');
  var count = args.length;
  String next() => '<${++count}>';
  final adjacent =
      'a'
      '${next()}'
      ''
      '${next()}b'
      'c$count'
      'd';
  print(adjacent);
  print(
    '${next()}'
    '-'
    '$count'
    '-$adjacent',
  );
  final buffer = StringBuffer('e')
    ..write(
      'f'
      'g'
      '$count'
      '水'
      'h${next()}',
    )
    ..writeln(
      'i'
      'j',
    )
    ..write(
      '$count'
      'k'
      "l$adjacent",
    );
  print(buffer);
}
